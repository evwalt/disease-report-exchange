const assert = require('node:assert/strict');
const { createHash } = require('node:crypto');
const { readFile } = require('node:fs/promises');
const { BlobServiceClient } = require('@azure/storage-blob');

async function main() {
    const storage = BlobServiceClient.fromConnectionString('UseDevelopmentStorage=true');
    const incoming = storage.getContainerClient('synthetic-partner');
    const results = storage.getContainerClient('batch-results');
    await incoming.createIfNotExists();
    await results.createIfNotExists();
    const fixture = await readFile('data/synthetic/report.hl7', 'utf8');
    const batch = fixture.replace('SAMPLE-001', 'CI-BATCH-1') + '\n'
        + fixture.replace('SAMPLE-001', 'CI-BATCH-2');
    const ready = await send('batch.hl7', batch, 'SftpCommit');
    const first = await waitForAck(ready.ack);
    assert.match(first.body, /MSA\|AA\|CI-BATCH-1/);
    assert.match(first.body, /MSA\|AA\|CI-BATCH-2/);
    await dispatch(ready.event);
    assert.deepEqual(await waitForAck(ready.ack), first);

    const rejected = await send('wrong.hl7', fixture.replace('SYNTHETIC-FACILITY', 'SYNTHETIC-OTHER')
        .replace('SAMPLE-001', 'CI-BATCH-WRONG'), 'SftpCommit');
    assert.match((await waitForAck(rejected.ack)).body, /WrongSender/);
    assert.ok(await results.getBlobClient(rejected.path + '.quarantine.hl7').exists());

    const malformed = await send('broken.hl7', 'NOT AN HL7 BATCH', 'SftpCommit');
    assert.match((await waitForAck(malformed.ack)).body, /InvalidBatch/);
    assert.ok(await results.getBlobClient(malformed.path + '.quarantine.hl7').exists());

    const partial = await send('partial.hl7', '', 'SftpCreate');
    await new Promise(resolve => setTimeout(resolve, 1000));
    assert.equal(await partial.ack.exists(), false);
    console.log('Azurite batch accepted twice with stable ACK, quarantined invalid uploads, and ignored SftpCreate');

    async function send(name, text, api) {
        const blob = incoming.getBlockBlobClient(name);
        const uploaded = await blob.uploadData(Buffer.from(text));
        const subject = `/blobServices/default/containers/${incoming.containerName}/blobs/${name}`;
        const etag = uploaded.etag.replace(/^"|"$/g, '');
        const id = createHash('sha256').update(`${subject}\n${etag}`).digest('hex').toUpperCase();
        const path = `${incoming.containerName}/${id}`;
        const event = {
            id,
            topic: '/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/local/providers/Microsoft.Storage/storageAccounts/devstoreaccount1',
            subject,
            eventType: 'Microsoft.Storage.BlobCreated',
            eventTime: new Date().toISOString(),
            dataVersion: '3',
            data: { api, eTag: etag, url: blob.url }
        };
        await dispatch(event);
        return { event, path, ack: results.getBlobClient(path + '.ack') };
    }
}

async function dispatch(event) {
    const response = await fetch('http://127.0.0.1:7071/runtime/webhooks/eventgrid?functionName=ReceivePartnerBatch', {
        method: 'POST',
        headers: { 'Content-Type': 'application/json', 'aeg-event-type': 'Notification' },
        body: JSON.stringify([event]),
        signal: AbortSignal.timeout(30000)
    });
    assert.ok(response.ok, `Event Grid webhook HTTP ${response.status}: ${await response.text()}`);
}

async function waitForAck(blob) {
    for (let attempt = 0; attempt < 20; attempt++) {
        if (await blob.exists()) return { body: (await blob.downloadToBuffer()).toString(), etag: (await blob.getProperties()).etag };
        await new Promise(resolve => setTimeout(resolve, 1000));
    }
    throw new Error(`Missing ACK ${blob.name}`);
}

main().catch(error => { console.error(error); process.exitCode = 1; });
