# Signature-Based Intrusion Detection with Suricata

**CSC 38000 Computer Security · Group G · The City College of New York**

This project builds a signature-based intrusion detection system with Suricata on Linux. Three virtual machines run on a private KVM/libvirt network: a Kali attacker, an Ubuntu sensor running Suricata, and an Ubuntu target web server. All traffic between Kali and the target is routed through the sensor in both directions, where Suricata inspects it against the Emerging Threats Open ruleset and our own `local.rules`. Suricata runs in IDS mode: it records alerts and never blocks traffic. EveBox displays the alerts.

A setup script (`scripts/setup.sh`) configures the sensor from one small settings file, so the lab can be rebuilt on a fresh VM in a few commands.

## What the lab demonstrates

- **Inline, symmetric visibility.** Requests and responses both pass through the sensor, so Suricata sees full TCP sessions and parses HTTP, which rules with `flow:established` require.
- **Custom signature detection.** Our 10 rules detect SQL injection, XSS, directory traversal, command injection, local file inclusion, `.env` file access and ICMP probes.
- **Alert review.** Each alert in EveBox shows a message and signature ID (SID) that maps back to a rule.

## Prerequisites

- A Linux host with **KVM/libvirt** (`virsh` and a configured libvirt virtual network).
- Three VMs on the same virtual network:
  - **Kali** (attacker)
  - **Ubuntu** (sensor, with one network interface; identify its name with `ip link`)
  - **Ubuntu Server** (target web server)
- **Tailscale** (optional): only needed if teammates reach Kali and EveBox remotely.
- Tested with:
  - Suricata: 8.0.3 (system mode)
  - KVM host, sensor and target: Ubuntu 26.04.1 LTS (`resolute`)
  - Attacker: Kali GNU/Linux Rolling 2026.3
  - EveBox: 0.32.0 (rev 0ec10170)
  - Nginx: 1.28.3 (Ubuntu)

### Host setup (one time)

On the KVM host (Ubuntu):

```bash
sudo apt update
sudo apt install qemu-system-x86 libvirt-daemon-system libvirt-clients bridge-utils virt-manager -y
sudo usermod -aG libvirt,kvm $USER     # log out and back in afterwards
kvm-ok                                  # from the cpu-checker package; confirms KVM acceleration
```

Create the three VMs in `virt-manager` and connect them to the same libvirt virtual network. To start them with the host:

```bash
sudo virsh autostart <KALI_VM_NAME>
sudo virsh autostart <SENSOR_VM_NAME>
sudo virsh autostart <TARGET_VM_NAME>
```

## Lab environment

| VM | IP | Role |
| --- | --- | --- |
| Kali-Attacker | `<ATTACKER_IP>` | Sends controlled HTTP and ICMP test traffic (curl, ping). |
| Suricata-Sensor (Ubuntu) | `<SENSOR_IP>` | Routes Kali ⇄ target traffic, runs Suricata on `<SENSOR_INTERFACE>` and EveBox. |
| Target-Web (Ubuntu Server) | `<WEB_SERVER>` | Nginx serves the web page on HTTP port 80. |

- All three VMs share the same libvirt virtual network, with DHCP reservations so their addresses never change.
- Our team used Tailscale to reach VMs running on one member's machine. If you run all three VMs on your own host, you don't need it.
- This lab runs entirely on your own machine; nothing here connects to the authors' servers.

```
Kali (<ATTACKER_IP>)  ⇄  Suricata sensor (<SENSOR_IP>)  ⇄  Target (<WEB_SERVER>)
                              │
                        eve.json → EveBox
```

> If your VMs use different addresses, configure your own values in the reservations (step 3), `config/network.conf` (step 4) and the routes (step 5).

## Lab setup

### 1. Clone the repository

On the sensor:

```bash
git clone https://github.com/Gaurabpun/csc38000-suricata-ids.git
cd csc38000-suricata-ids
```

### 2. Install the software

On the **sensor**:

```bash
sudo add-apt-repository ppa:oisf/suricata-stable
sudo apt update
sudo apt install suricata jq
suricata -V
```

Install EveBox on the sensor from its apt repository:

```bash
sudo apt-get install curl
sudo curl -fsSL https://evebox.org/files/evebox.asc -o /etc/apt/keyrings/evebox.asc
echo "deb [signed-by=/etc/apt/keyrings/evebox.asc] https://evebox.org/files/debian stable main" | sudo tee /etc/apt/sources.list.d/evebox.list
sudo apt-get update
sudo apt-get install evebox
```

On the **target**:

```bash
sudo apt update
sudo apt install nginx
```

Nginx serves its default page on port 80.

**Optional, for remote access:** install Tailscale on the sensor and on Kali, then sign in with the link it prints:

```bash
curl -fsSL https://tailscale.com/install.sh | sh
sudo tailscale up
tailscale ip -4
```

On the sensor, also allow EveBox's port in from the Tailscale interface only: `sudo ufw allow in on tailscale0`. On Kali, enable SSH with `sudo systemctl enable --now ssh`.

### 3. Reserve the VM addresses (KVM host)

Find each VM's MAC address on the host:

```bash
sudo virsh list --all
sudo virsh domiflist <VM_NAME>
```

Then reserve an address for each one. **The MAC addresses and IP addresses below are placeholders; use your own values.**

```bash
sudo virsh net-update <NETWORK_NAME> add ip-dhcp-host "<host mac='<TARGET_MAC>' name='<TARGET_VM_NAME>' ip='<WEB_SERVER>'/>" --live --config
sudo virsh net-update <NETWORK_NAME> add ip-dhcp-host "<host mac='<KALI_MAC>' name='<KALI_VM_NAME>' ip='<ATTACKER_IP>'/>" --live --config
sudo virsh net-update <NETWORK_NAME> add ip-dhcp-host "<host mac='<SENSOR_MAC>' name='<SENSOR_VM_NAME>' ip='<SENSOR_IP>'/>" --live --config
```

Restart each VM's networking (or reboot the VM) so it picks up its reserved address.

### 4. Configure the sensor with the setup script

On the **sensor**, download the Emerging Threats rules first (the script checks for them), then create your settings file:

```bash
sudo suricata-update
cp config/network.conf.example config/network.conf
nano config/network.conf
```

`config/network.conf` holds the values for your lab:

| Setting | Meaning | Example |
| --- | --- | --- |
| `INTERFACE` | Network interface Suricata captures on | `enp1s0` |
| `ATTACKER_IP` | Kali VM | `192.168.122.12` |
| `SENSOR_IP` | This sensor VM | `192.168.122.57` |
| `WEB_SERVER` | Target web server (our rules protect this address) | `192.168.122.250` |
| `HOME_NET` | Network Suricata treats as protected | `192.168.122.250/32` |
| `GATEWAY` | Libvirt gateway | `192.168.122.1` |
| `SURICATA_YAML` | Suricata's original configuration file | `/etc/suricata/suricata.yaml` |
| `LOCAL_RULES` | Where our rules are installed | `/var/lib/suricata/rules/local.rules` |

Run the script from the repository root:

```bash
sudo ./scripts/setup.sh
```

It validates your settings and then does the following. It never edits your original `suricata.yaml`; the first run saves a `.backup` copy beside it.

| Step | Result |
| --- | --- |
| Generate `/etc/suricata/suricata.generated.yaml` | Sets `HOME_NET`, defines `WEB_SERVER`, captures on `INTERFACE`, and lists `local.rules` |
| Add a capture filter | `not host <SENSOR_IP> and not ether src <SENSOR_MAC>`: excludes traffic involving the sensor's own IP and packets originating from the sensor's MAC address, helping prevent duplicate capture of forwarded traffic. |
| Install `rules/local.rules` | Copied to `LOCAL_RULES` |
| Write `/etc/sysctl.d/99-suricata-routing.conf` | Turns on IP forwarding and turns off ICMP redirects (otherwise hosts are told to bypass the sensor) |
| Validate with `suricata -T` | Stops with an error if anything is wrong |
| Add a systemd drop-in and restart Suricata | The service runs with the generated file, including after reboots |

If anything fails part-way, the script restores the previous files. Options:

- `--no-systemd`: generate and validate only, without touching the Suricata service.
- `--no-routing`: skip the forwarding and redirect settings.

Confirm the service uses the generated file and loaded every rule:

```bash
systemctl show suricata -p ExecStart             # should contain suricata.generated.yaml
sudo grep -E "rules (loaded|failed)" /var/log/suricata/suricata.log | tail -n 1
```

**Re-run `setup.sh` whenever** `config/network.conf` or `rules/local.rules` changes, or the sensor's network card changes (a new MAC address). Don't edit `suricata.generated.yaml` by hand, because the script regenerates it.

### 5. Route traffic through the sensor

The script prepares the sensor, but Kali and the target must send their traffic to it. Set these routes once on each VM; the versions below survive reboots.

On **Kali** (NetworkManager). `"Wired connection 1"` is the profile name on our Kali VM; list yours with `nmcli connection show` and use that name instead:

```bash
sudo nmcli connection modify "Wired connection 1" +ipv4.routes "<WEB_SERVER>/32 <SENSOR_IP>"
sudo nmcli connection up "Wired connection 1"
```

On the **target** (Netplan), edit the file in `/etc/netplan/` (usually `50-cloud-init.yaml`; check `ls /etc/netplan`) so the relevant interface block looks like this, replacing the placeholders with your values, then run `sudo netplan apply`:

```yaml
network:
  version: 2
  ethernets:
    <TARGET_INTERFACE>:
      dhcp4: true
      routes:
        - to: <ATTACKER_IP>/32
          via: <SENSOR_IP>
```

> For a quick test, `sudo ip route replace <WEB_SERVER>/32 via <SENSOR_IP>` (on Kali) and `sudo ip route replace <ATTACKER_IP>/32 via <SENSOR_IP>` (on the target) work immediately, but they disappear at reboot.

Verify both directions:

```bash
traceroute "$WEB_SERVER"        # on Kali: hop 1 should be the sensor
ip route get "$ATTACKER_IP"     # on the target: should show "via <SENSOR_IP>"
```

Both machines must route through the same sensor. If one still points at an old address, Suricata sees only half of each conversation (see Troubleshooting).

### 6. Start EveBox

EveBox runs on the sensor and reads `/var/log/suricata/eve.json`. To try it in the foreground:

```bash
sudo evebox server --datastore sqlite --disable-authentication --input /var/log/suricata/eve.json --host 0.0.0.0
```

To keep it running across reboots, create a systemd service:

```bash
sudo mkdir -p /var/lib/evebox
sudo tee /etc/systemd/system/evebox.service > /dev/null << 'EOF'
[Unit]
Description=EveBox Suricata Alert Management Web UI
After=network.target suricata.service
Wants=suricata.service

[Service]
Type=simple
WorkingDirectory=/var/lib/evebox
ExecStart=/usr/bin/evebox server --datastore sqlite --data-directory /var/lib/evebox --disable-authentication --input /var/log/suricata/eve.json --host 0.0.0.0
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF
sudo systemctl daemon-reload
sudo systemctl enable --now evebox.service
```

EveBox listens on port `5636` with a self-signed certificate, so the browser warns about it; proceed anyway. Open `https://<SENSOR_IP>:5636/` and confirm new events appear.

> `--disable-authentication` and `--host 0.0.0.0` are fine for a closed lab, but anyone who can reach port 5636 can read the alerts. Don't expose it beyond the lab network or Tailscale.

## Running the demo

Archive old alerts in EveBox first, then run these from Kali. The [demo checklist](docs/demo.md) has the rehearsal notes.

| Test | Command | Expected alert |
| --- | --- | --- |
| Baseline | `curl -i "http://$TARGET/"` | None (logged as an HTTP event only) |
| SQL injection | `curl -i "http://$TARGET/?id=1%20UNION%20SELECT%201"` | 1000381 |
| XSS | `curl -i "http://$TARGET/?q=%3Cscript%3Ealert(1)%3C/script%3E"` | 1000382 |
| Local file inclusion | `curl -i "http://$TARGET/?file=/etc/passwd"` | 1000385 |

Before running the commands, set the target variable on Kali:

```bash
TARGET="<WEB_SERVER>"
```

ET rules may raise extra alerts alongside ours; our SIDs start with `1000`, ET's with `20`.

### Testing every rule

Run the full set from Kali to exercise all 10 signatures:

```bash
TARGET="<WEB_SERVER>"

ping -c 1 "$TARGET"                                                          # 1000380
curl -s -g "http://$TARGET/?id=1%20UNION%20SELECT%201,2" > /dev/null         # 1000381
curl -s -g "http://$TARGET/?q=%3Cscript%3Ealert(1)%3C/script%3E" > /dev/null # 1000382
curl -s -g --path-as-is "http://$TARGET/../../../../etc/passwd" > /dev/null  # 1000383 and 1000385
curl -s -g "http://$TARGET/?cmd=%3Bwhoami" > /dev/null                       # 1000384
curl -s -X POST "http://$TARGET/" -d "user=admin UNION SELECT 1,2" > /dev/null          # 1000389
curl -s -X POST "http://$TARGET/" -d "comment=<script>alert(1)</script>" > /dev/null    # 1000390
curl -s -g "http://$TARGET/%2e%2e%2f%2e%2e%2f" > /dev/null                   # 1000391
curl -s -g "http://$TARGET/.env" > /dev/null                                 # 1000392
```

### Our results

| Test case | Observed result |
| --- | --- |
| `GET /` | HTTP 200. No alert in EveBox; the request appears only as an HTTP event. |
| `GET /?id=1%20UNION%20SELECT%201` | HTTP 200. EveBox showed **Possible SQL Injection** (SID `1000381`). |
| `GET /?q=%3Cscript%3Ealert(1)%3C/script%3E` | HTTP 200. EveBox showed **Possible XSS Attack** (SID `1000382`). |
| `GET /?file=/etc/passwd` | HTTP 200. EveBox showed **Possible Local File Inclusion** (SID `1000385`). |

A server response and a Suricata alert are separate observations: the IDS detects the attempt whether or not the attack succeeds.

## Detection rules

All rules protect `$WEB_SERVER` (the target address from `config/network.conf`). HTTP rules use `flow:established,to_server`.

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

### Changing the target IP

Set `WEB_SERVER` and `HOME_NET` in `config/network.conf` to the new address and run `sudo ./scripts/setup.sh` again. Update the routes on Kali and the target to use the new addresses as well. The rules read `$WEB_SERVER`, so they don't need editing.

## Reading the results

| Evidence | What it tells you |
| --- | --- |
| EveBox Inbox | Alerts with message, SID, source and destination. |
| EveBox Events | Non-alert HTTP and flow records, e.g. the baseline request. |
| `eve.json` flow records | `pkts_toserver` and `pkts_toclient` both above zero confirm symmetric routing; `"alerted": true` shows a rule matched. |

## Repository layout

| Path | Contents |
| --- | --- |
| [rules/local.rules](rules/local.rules) | Our 10 Suricata signatures. |
| [scripts/setup.sh](scripts/setup.sh) | Configures the sensor: generated YAML, rules, capture filter, routing settings, service. |
| [config/network.conf.example](config/network.conf.example) | Template for your lab's addresses. Copy it to `config/network.conf` (not committed). |
| [docs/demo.md](docs/demo.md) | Rehearsal and presentation checklist. |
| [.gitignore](.gitignore) | Excludes logs, `*.log` files, and editor and macOS metadata. |

## Troubleshooting

| Symptom | What to check |
| --- | --- |
| Homepage fails to load | Nginx is running on the target, and Kali is using `<WEB_SERVER>:80`. |
| Request works but no alert | Run `traceroute "$TARGET"` from Kali: the sensor must be hop 1. Confirm the rules loaded with no failures (`rules failed` in `/var/log/suricata/suricata.log`). |
| No Kali requests in `eve.json` at all, only replies | Kali is bypassing the sensor, usually because ICMP redirects are on. Check `sysctl net.ipv4.conf.all.send_redirects net.ipv4.conf.<SENSOR_INTERFACE>.send_redirects` (both `0`), look for `ICMP redirect` with `sudo tcpdump -ni <SENSOR_INTERFACE> icmp`, then run `sudo ip route flush cache` on Kali and the target. Re-run `setup.sh` if the sysctl file is missing. |
| EveBox alerts starting with `SURICATA STREAM` or `SURICATA HTTP unable to match response to request` | Suricata is seeing only part of each conversation. Kali and the target must both route through the same sensor (`ip route get` on each). Clear any old route that points at a different sensor, including saved ones in `nmcli` and Netplan. |
| Every packet appears twice in `tcpdump`, or flow counts look doubled | The capture filter may be missing or have a stale MAC address. Check `bpf-filter` in `suricata.generated.yaml`, and re-run `setup.sh` if the sensor's network card changed. |
| Alerts about the network gateway talking to the sensor on port 5636 | That is the host browsing EveBox. The capture filter hides traffic involving the sensor's own IP and traffic originating from its MAC address; re-run `setup.sh` if the filter is missing. |
| Flow records show `pkts_toclient: 0` | Return traffic bypasses the sensor: check the target's route to `<ATTACKER_IP>`. |
| Traversal rule doesn't fire | Use `curl --path-as-is`, otherwise curl removes `../` before sending. |
| Nothing appears when using a Tailscale address | Tailscale traffic may bypass the sensor. Always send test traffic to the target's configured lab address (`$TARGET`). |
| `setup.sh` says the default rules are missing | Run `sudo suricata-update` first. |
| `setup.sh` could not read `ExecStart` | Re-run with `--no-systemd` and start Suricata yourself with `suricata -c /etc/suricata/suricata.generated.yaml --af-packet`. |
| Alert in `eve.json` but not in EveBox | Check EveBox's input path, its time filter, and the Archive (archived alerts leave the Inbox). |
