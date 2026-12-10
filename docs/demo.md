# Live demo checklist

From the Kali VM, send baseline and attack requests through the Suricata sensor to the target server 192.168.122.250 and verify alerts in EveBox.

| Request path | Expected server response | Expected custom alert |
| --- | --- | --- |
| `GET /` | `200 OK` (Home page) | None |
| `GET /?id=1%20UNION%20SELECT%201` | `200 OK` (Home page) | Possible SQL Injection (`1000381`) |
| `GET /?q=%3Cscript%3Ealert(1)%3C/script%3E` | `200 OK` or `404 Not Found` | Web scanner recon alert (sets `csc380.webrecon` `xbit`) |
| `GET /.git/config` | `404 Not Found` (or config file) | Sensitive Git Configuration Requested (`1000393`) + Sequence B Complete (`1000401`) |

Show the custom rules, send all four requests, and point out the alert messages and SIDs (1000381, 1000393) in EveBox.
