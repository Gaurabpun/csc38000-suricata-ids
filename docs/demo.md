# Live demo checklist

From the Kali VM, send baseline and attack requests through the Suricata sensor to the target server 192.168.122.250 and verify alerts in EveBox.

| Request path | Expected server response | Expected custom alert |
| --- | --- | --- |
| `GET /` | `200 OK` | None |
| `GET /?id=1%20UNION%20SELECT%201` | `200 OK` | Possible SQL Injection (`1000381`) |
| `GET /?q=%3Cscript%3Ealert(1)%3C/script%3E` | `200 OK` | 	Possible XSS Attack (`1000382`) |
| `GET /?file=/etc/passwd` | `200 OK` | Possible Local File Inclusion (`1000385`) |

Show the custom rules, send all four requests, and point out the alert messages and SIDs Ex: (1000381, 1000385) in EveBox.
