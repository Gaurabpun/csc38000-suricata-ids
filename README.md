# Signature-Based Intrusion Detection with Suricata

**CSC 38000 Computer Security · Group G · The City College of New York**

This project uses a Suricata sensor on Ubuntu to monitor traffic in a private lab. Suricata applies custom signatures to the traffic it receives and records an alert when an alerting rule matches. The demo compares a normal HTTP request with traffic that matches a signature, then uses the alert message and signature ID (SID) to connect the result to the rule.

## What the lab demonstrates

- **Passive monitoring.** The client sends HTTP requests to the lab web server, and Suricata inspects the traffic visible to its capture interface.
- **Custom detection.** The rules cover individual events and sequences of related requests.
- **Alert review.** Compare the timestamp, message, and SID in EveBox, which reads Suricata’s EVE event log.

## Before you start

| Component | Role in the lab |
| --- | --- |
| Ubuntu VM with Suricata | Captures lab traffic and loads the custom rules. |
| Kali VM | Sends controlled requests to the web server. |
| Private lab network | Connects the client and server and provides traffic visibility to the sensor. |
| HTTP web server | Nginx serves the [lab homepage](site/index.html) at `192.168.122.250:80`. |
| EveBox | Runs on the Ubuntu VM and displays events from the sensor’s `eve.json` log. |

## Lab setup

1. Clone the project and open the repository directory.

   ```bash
   git clone https://github.com/Gaurabpun/csc38000-suricata-ids.git
   cd csc38000-suricata-ids
   ```

2. Serve `site/index.html` from Nginx on the private lab web server at `192.168.122.250:80`.
3. On Ubuntu, configure Suricata to capture the lab traffic with AF_PACKET. Load [local.rules](local.rules) and validate the Suricata configuration before running the demo.
4. Verify that EveBox displays events from `/var/log/suricata/eve.json` on the Ubuntu sensor. The capture interface and EveBox configuration are managed in the lab.

## Running the demo

The [live demo checklist](docs/demo.md) contains the rehearsal notes. The results below come from the final presentation.

1. Open the baseline page from the test client. Confirm that the server responds and check for new alerts from the demo rule.
2. Run the team's matching test case in the private lab. Check the alert message and SID against `local.rules`.
3. Record the actual HTTP response, timestamp, and SID for each test. A server response and a Suricata alert are separate observations.
4. After the demo, stop the lab services you started and keep the evidence you need for the presentation.

| Test case | Observed result |
| --- | --- |
| Normal homepage request | The server responded and EveBox showed no alert for the request. |
| HTTP request matching the SQL injection signature | Nginx returned HTTP 404. EveBox showed **Possible SQL Injection** (SID `1000381`). |
| HTTP request matching the XSS signature | Nginx returned HTTP 200. EveBox showed **Possible XSS Attack** (SID `1000382`). |
| Sequence B | The final request returned HTTP 404. EveBox showed **Sensitive Git Configuration Requested** (SID `1000393`) and the sequence completion alert (SID `1000401`). |

## Reading the results

| Evidence | What it tells you |
| --- | --- |
| `eve.json` | Structured event records, including alert details when configured. |
| EveBox | A dashboard view of the ingested events for comparing timestamps and signatures. |

## Repository layout

| Path | Contents |
| --- | --- |
| [local.rules](local.rules) | Custom Suricata signatures, kept at the repository root. |
| [site/index.html](site/index.html) | Homepage served by the lab web server. |
| [docs/demo.md](docs/demo.md) | Current rehearsal and presentation checklist. |
| [.gitignore](.gitignore) | Excludes the local logs directory, `*.log` files, and editor and macOS metadata. |

## Detection rules

| Example alert | SID | What Suricata checks |
| --- | --- | --- |
| Possible SQL Injection | `1000381` | A SQL-related pattern in the HTTP request URI. |
| Possible XSS Attack | `1000382` | A script-related pattern in the HTTP request URI. |
| ICMP Ping Detected | `1000380` | ICMP echo request traffic. |

The file contains 16 rules, including HTTP URI and request-body checks, ICMP detection, and two stateful sequences. The sequence rules use Suricata’s `xbits` to remember earlier activity. Sequence B’s first stage (SID `1000400`) sets that state with `noalert`.

See [local.rules](local.rules) for the full rule set. A matching signature identifies traffic for review. Confirming its impact requires examining the server response and other evidence. Detection also depends on which traffic reaches the capture interface.

## Troubleshooting

| Symptom | What to check |
| --- | --- |
| The homepage fails to load | Confirm the server is running and the client uses the right IP address and HTTP port. |
| The server responds but the expected alert is missing | Confirm the sensor sees the request and that it loaded the rule with the expected SID. Check the rule destination against the actual server address. |
| The alert is in the sensor log but missing in EveBox | Check the EVE log input configured for EveBox and the dashboard's time filter. |

## Project presentation

[CSC 38000 Group G final presentation](https://docs.google.com/presentation/d/1jX6EA32kF4djVq_BWv1ZcvbbwN2NDFwUrm0LvM6H_iA/edit)