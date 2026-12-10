# Signature-Based Intrusion Detection with Suricata

**CSC 38000 Computer Security · Group G · The City College of New York**

This project builds a signature-based intrusion detection system with Suricata on Linux. Three virtual machines run on a private KVM/libvirt network: a Kali attacker, an Ubuntu sensor running Suricata, and an Ubuntu target web server. All traffic between Kali and the target is routed through the sensor in both directions, where Suricata inspects it against the Emerging Threats Open ruleset and our own `local.rules`. Suricata runs in IDS mode: it records alerts and never blocks traffic. EveBox displays the alerts.

## What the lab demonstrates

- **Inline, symmetric visibility.** Requests and responses both pass through the sensor, so Suricata sees full TCP sessions and parses HTTP, which rules with `flow:established` require.
- **Custom signature detection.** Our 10 rules detect SQL injection, XSS, directory traversal, command injection, local file inclusion, `.env` file access and ICMP probes.
- **Alert review.** Each alert in EveBox shows a message and signature ID (SID) that maps back to a rule.

## Lab environment

| VM | IP | Role |
| --- | --- | --- |
| Kali-Attacker | `192.168.122.12` | Sends controlled HTTP and ICMP test traffic (curl, ping). |
| Suricata-Sensor (Ubuntu) | `192.168.122.57` | Routes Kali ⇄ target traffic, runs Suricata on `enp1s0` and EveBox. |
| Target-Web (Ubuntu Server) | `192.168.122.250` | Nginx serves the web page on HTTP port 80. |

- All three VMs share the libvirt `default` network (`192.168.122.0/24`), with DHCP reservations so their addresses never change.
- Group members reach Kali and EveBox remotely through Tailscale. Tailscale is only for access; attack traffic always uses the `192.168.122.x` addresses.

```
Kali (.12)  ⇄  Suricata sensor (.57)  ⇄  Target (.250)
                     │
               eve.json → EveBox
```

## Lab setup

### 1. Clone the repository

```bash
git clone https://github.com/Gaurabpun/csc38000-suricata-ids.git
cd csc38000-suricata-ids
```

### 2. Reserve the VM addresses (KVM host)

```bash
sudo virsh net-update default add ip-dhcp-host "<host mac='52:54:00:db:60:57' name='target-web' ip='192.168.122.250'/>" --live --config
sudo virsh net-update default add ip-dhcp-host "<host mac='52:54:00:83:a4:02' name='kali-attacker' ip='192.168.122.12'/>" --live --config
sudo virsh net-update default add ip-dhcp-host "<host mac='52:54:00:16:06:ab' name='suricata-sensor' ip='192.168.122.57'/>" --live --config
```

### 3. Route traffic through the sensor

On the **sensor**, enable forwarding and stop ICMP redirects, which would tell Kali to bypass the sensor:

```bash
echo -e "net.ipv4.ip_forward=1\nnet.ipv4.conf.all.send_redirects=0\nnet.ipv4.conf.enp1s0.send_redirects=0" | sudo tee /etc/sysctl.d/99-suricata-routing.conf
sudo sysctl --system
```

On **Kali**, send traffic for the target through the sensor:

```bash
sudo nmcli connection modify "Wired connection 1" +ipv4.routes "192.168.122.250/32 192.168.122.57"
sudo nmcli connection up "Wired connection 1"
```

On the **target**, send replies to Kali back through the sensor by adding this under `enp1s0` in its Netplan file, then running `sudo netplan apply`:

```yaml
routes:
  - to: 192.168.122.12/32
    via: 192.168.122.57
```

Verify both directions:

```bash
traceroute 192.168.122.250        # on Kali: hop 1 is 192.168.122.57
ip route get 192.168.122.12       # on the target: "via 192.168.122.57"
```

### 4. Load and validate the rules (sensor)

ET Open is installed with `suricata-update`. Copy our rules next to it:

```bash
sudo suricata-update
sudo cp local.rules /var/lib/suricata/rules/local.rules
```

`/etc/suricata/suricata.yaml` should capture on `enp1s0` with AF_PACKET and list both rule files:

```yaml
rule-files:
  - suricata.rules
  - /var/lib/suricata/rules/local.rules
```

Validate, then restart:

```bash
sudo suricata -T -c /etc/suricata/suricata.yaml -v
sudo systemctl restart suricata
```

### 5. Check EveBox

EveBox runs on the sensor and reads `/var/log/suricata/eve.json`. Open it in a browser and confirm new events appear.

## Running the demo

Archive old alerts in EveBox first, then run these from Kali. The [demo checklist](docs/demo.md) has the rehearsal notes.

| Test | Command | Expected alert |
| --- | --- | --- |
| Baseline | `curl -i "http://192.168.122.250/"` | None (logged as an HTTP event only) |
| SQL injection | `curl -i "http://192.168.122.250/?id=1%20UNION%20SELECT%201"` | 1000381 |
| XSS | `curl -i "http://192.168.122.250/?q=%3Cscript%3Ealert(1)%3C/script%3E"` | 1000382 |
| Local file inclusion | `curl -i "http://192.168.122.250/?file=/etc/passwd"` | 1000385 |

ET rules may raise extra alerts alongside ours; our SIDs start with `1000`, ET's with `20`.

### Results from the final presentation

| Test case | Observed result |
| --- | --- |
| `GET /` | HTTP 200. No alert in EveBox; the request appears only as an HTTP event. |
| `GET /?id=1%20UNION%20SELECT%201` | Nginx returned HTTP 404. EveBox showed **Possible SQL Injection** (SID `1000381`). |
| `GET /?q=%3Cscript%3Ealert(1)%3C/script%3E` | HTTP 200. EveBox showed **Possible XSS Attack** (SID `1000382`). |
| `GET /?file=/etc/passwd` | HTTP 200. EveBox showed **Possible Local File Inclusion** (SID `1000385`). |

A server response and a Suricata alert are separate observations: the IDS detects the attempt whether or not the attack succeeds.

## Detection rules

All rules target `192.168.122.250`. HTTP rules use `flow:established,to_server`.

| SID | Alert | What Suricata checks |
| --- | --- | --- |
| 1000380 | ICMP Ping Detected | ICMP echo request |
| 1000381 | Possible SQL Injection | `UNION SELECT` in the normalized URI |
| 1000382 | Possible XSS Attack | `<script` in the normalized URI |
| 1000383 | Possible Directory Traversal | `../` in the raw URI |
| 1000384 | Possible Command Injection | `;whoami` in the URI |
| 1000385 | Possible Local File Inclusion | `/etc/passwd` in the URI |
| 1000389 | Possible SQL Injection in Request Body | `UNION ... SELECT` in the request body |
| 1000390 | Possible XSS in Request Body | `<script` or `%3cscript` in the request body |
| 1000391 | Possible Encoded Directory Traversal | `%2e%2e%2f` in the raw URI |
| 1000392 | Sensitive Environment File Requested | Request for `/.env` |

## Reading the results

| Evidence | What it tells you |
| --- | --- |
| EveBox Inbox | Alerts with message, SID, source and destination. |
| EveBox Events | Non-alert HTTP and flow records, e.g. the baseline request. |
| `eve.json` flow records | `pkts_toserver` and `pkts_toclient` both above zero confirm symmetric routing; `"alerted": true` shows a rule matched. |

## Repository layout

| Path | Contents |
| --- | --- |
| [local.rules](local.rules) | Our 10 Suricata signatures. |
| [docs/demo.md](docs/demo.md) | Rehearsal and presentation checklist. |
| [.gitignore](.gitignore) | Excludes logs, `*.log` files, and editor and macOS metadata. |

## Troubleshooting

| Symptom | What to check |
| --- | --- |
| Homepage fails to load | Nginx is running on the target, and Kali uses `192.168.122.250:80`. |
| Request works but no alert | Run `traceroute 192.168.122.250` from Kali: the sensor must be hop 1. Confirm `suricata -T` loads `local.rules` with no failed rules. |
| Flow records show `pkts_toclient: 0` | Return traffic bypasses the sensor: check the target's route to `192.168.122.12`. |
| Traversal rule doesn't fire | Use `curl --path-as-is`, otherwise curl removes `../` before sending. |
| Nothing appears when using a `100.x` address | That's Tailscale, which bypasses the sensor. Always attack `192.168.122.250`. |
| Alert in `eve.json` but not in EveBox | Check EveBox's input path and its time filter. |

## Project presentation

[CSC 38000 Group G final presentation](https://docs.google.com/presentation/d/1jX6EA32kF4djVq_BWv1ZcvbbwN2NDFwUrm0LvM6H_iA/edit)
