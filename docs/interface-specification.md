# Interface specification

## Transport and layout

Post one UTF-8 HL7 v2.5.1 observation report to `/api/reports` with `Content-Type: application/hl7-v2`. The request may use CR, LF, or CRLF as segment separators. The worker accepts up to 256 KiB. Client and fixture identifiers use obvious synthetic values. The first segment declares the field separator in MSH-1 and the component, repetition, escape, and subcomponent characters in MSH-2. This profile handles the five delimiter escapes, highlighting, line breaks, and UTF-8 hexadecimal escapes. Use the first PID-11 address for routing.

| Segment | Required data | Interpretation |
| --- | --- | --- |
| MSH, first and unique | MSH-4, MSH-9, MSH-10, MSH-12 | Sending facility namespace, `ORU^R01`, message control ID, and `2.5.1` |
| PID, unique | PID-3, PID-11.9 | Repeated patient identifiers, residence county, and optional city and state in PID-11.3 and PID-11.4 |
| OBR, one or more | OBR-4, OBR-22 when an OBX lacks OBX-14 | Order code and fallback observation timestamp |
| OBX, one or more per order | OBX-3, OBX-5, OBX-11, and OBX-14 when OBR-22 is empty | Observation code, repeated values, status, and observation timestamp |

Timestamps use HL7 compact calendar dates through second precision, with an optional fraction after seconds and four-digit UTC offset. The latency view uses UTC for timestamps without offsets and reports elapsed whole seconds. The observation groups, identifiers, and routing decision serialize to equivalent JSON and XML. Routing checks Berkeley in Alameda and Long Beach and Pasadena in Los Angeles before falling back to the county. Assignments are persisted as jurisdiction names for downstream delivery.

[HL7 v2.5.1 observation reporting](https://hl7.eu/HL7v2x/v251/std251/ch07.html) · [HL7 v2.5.1 control and acknowledgments](https://hl7.eu/HL7v2x/v251/std251/ch02.html)

## Acknowledgments and retries

| Condition | HTTP | MSA-1 |
| --- | --- | --- |
| Accepted and assigned to a jurisdiction | 200 | AA |
| Accepted into jurisdiction review | 202 | AA |
| Missing or malformed required content | 422 | AE |
| Unsupported message type or version | 400 | AR |
| Sender and control ID already used with changed content | 409 | AE |
| Invalid UTF-8 or oversized body | 400 or 413 | No HL7 ACK |
| Database unavailable or timed out | 503 | No HL7 ACK |

The ACK echoes MSH-10 in MSA-2. Errors use ERR-2 for the location and ERR-3 for the code. The sender should keep the payload and resend identical content after a 503 or interrupted response. Repeating the same sender, control ID, and content returns the stored ACK and HTTP outcome. Corrected content needs a new control ID. Missing or invalid key fields prevent sender-key deduplication.

| ERR-3 | Meaning |
| --- | --- |
| 100 | Required segment missing, duplicated, or out of sequence |
| 101 | Required field missing |
| 102 | Field, delimiter, escape, or timestamp format invalid |
| 200 | Unsupported message type or event |
| 203 | Unsupported version |
| 205 | Control ID reused with different content |

## Rhapsody concept mapping

| Exchange component | Rhapsody concept | How the behavior maps |
| --- | --- | --- |
| HTTP intake and synchronous ACK | Communication point | An input communication point receives and acknowledges the sender's message. |
| Order and observation processing, county assignment | Route and conditional connectors | A route passes a message between communication points and branches on content. |
| HL7 validation and canonical mapping | Filters | Validation and mapping steps inspect fields and transform a message inside a route. |
| Durable intake record and stable ACK correlation | Message tracking | Correlate sender and control ID with the processing result, analogous to tracking messages and responses. The SQL deduplication rule is specific to this project. |
| Manual review and replay | Error and Hold queues and Management Console | Operators inspect queued errors and resume eligible messages. |

[Rhapsody Integration Engine technical brochure](https://rhapsody.health/wp-content/uploads/2023/03/Product_brochure_Rhapsody-Integration-Engine_2023.pdf) · [Rhapsody reference guide on message tracking](https://han.ne.gov/JAH/Rhapsody%20Integration%20Engine%202.4%20-%20Administration%20Manual.pdf#page=66) · [Rhapsody operator training](https://rhapsody.health/education/rhapsody-professional-certification/)

## Legacy fixed-width layout

Records are 36 characters. Pad text fields with spaces on the right. The VB.NET and C# parsers return `OK|id|county|yyyy-MM-dd|code` or `Error|Width`, `Error|Field`, or `Error|Date`. Pipes are forbidden in fields. The parser checks width, required fields, and the calendar date in that order.

| Positions, inclusive | Field |
| --- | --- |
| 1–10 | Synthetic patient identifier |
| 11–22 | County name |
| 23–30 | Laboratory date, YYYYMMDD |
| 31–36 | Result code |
