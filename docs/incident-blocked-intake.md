# Blocked intake incident drill

## Expected sequence and evidence

CI induces SQL lock contention against the live intake endpoint. The measured values come from a [CI run](https://github.com/evwalt/disease-report-exchange/actions/runs/52827826378) on December 30, 2026.

| Event | Evidence | Measured value |
| --- | --- | --- |
| An open transaction acquired an exclusive table lock on intake | SQL lock request and blocker session | Session 56, 19:55:33 UTC |
| Two concurrent intake requests reached SQL | `sys.dm_exec_requests` joined to `sys.dm_tran_locks` | Session 52 waited on session 56 with `LCK_M_IS` against its exclusive object lock |
| Requests timed out and received HTTP 503 | HTTP status and timeline for both requests | Both returned 503 by 19:55:41 UTC |
| CI stopped the blocking session and checked for commits | Lock release and SQL assertion | Neither timed-out report had been committed |
| Clients retried both original messages and repeated the requests | ACK body comparison and stored report counts | Matching acknowledgments, one stored report for each control ID |
| Intake recovered | Elapsed seconds from the start of induction | 9 seconds, at 19:55:42 UTC |

## Diagnosis and remediation

An uncommitted transaction holding an exclusive object lock can prevent receipt processing from reaching the intake table. Correlate the waiting session with the blocking session ID, lock resource, and wait type. CI kills its own blocker and checks that the timed-out requests did not commit. A sender's retry preserves the original control ID and payload so that a prior commit still returns the same acknowledgment.
