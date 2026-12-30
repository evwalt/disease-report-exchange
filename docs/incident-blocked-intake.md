# Blocked intake incident drill

## Expected sequence and evidence

CI induces SQL lock contention against the live intake endpoint. The timeline below takes its measured values from the job summary and the blocking evidence artifact.

| Event | Evidence | Measured value |
| --- | --- | --- |
| An open transaction acquired an exclusive table lock on intake | SQL lock request and blocker session | RESULT_PENDING |
| Two concurrent intake requests reached SQL | `sys.dm_exec_requests` joined to `sys.dm_tran_locks` | RESULT_PENDING |
| Requests timed out and received HTTP 503 | HTTP status and timeline for both requests | RESULT_PENDING |
| CI stopped the blocking session and checked for commits | Lock release and SQL assertion | RESULT_PENDING |
| Clients retried both original messages and repeated the requests | ACK body comparison and stored report counts | RESULT_PENDING |
| Intake recovered | Elapsed seconds from the start of induction | RESULT_PENDING |

## Diagnosis and remediation

An uncommitted transaction holding an exclusive object lock can prevent receipt processing from reaching the intake table. Correlate the waiting session with the blocking session ID, lock resource, and wait type. CI kills its own blocker and checks that the timed-out requests did not commit. A sender's retry preserves the original control ID and payload so that a prior commit still returns the same acknowledgment.
