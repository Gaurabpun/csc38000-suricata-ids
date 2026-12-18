# Signature-Based Intrusion Detection with Suricata

**CSC 38000 Computer Security · Group G · The City College of New York**

This project builds a signature-based intrusion detection system with Suricata on Linux. Three virtual machines run on a private KVM/libvirt network: a Kali attacker, an Ubuntu sensor running Suricata, and an Ubuntu target web server. All traffic between Kali and the target is routed through the sensor in both directions, where Suricata inspects it against the Emerging Threats Open ruleset and our own `local.rules`. Suricata runs in IDS mode: it records alerts and never blocks traffic. EveBox displays the alerts.

## What the lab demonstrates

- **Inline, symmetric visibility.** Requests and responses both pass through the sensor, so Suricata sees full TCP sessions and parses HTTP, which rules with `flow:established` require.
- **Custom signature detection.** Our 10 rules detect SQL injection, XSS, directory traversal, command injection, local file inclusion, `.env` file access and ICMP probes.
- **Alert review.** Each alert in EveBox shows a message and signature ID (SID) that maps back to a rule.

## Prerequisites

- A Linux host with **KVM/libvirt** (`virsh`, the `default` network on `192.168.122.0/24`).
- Three VMs on that network:
  - **Kali** (attacker)
  - **Ubuntu** (sensor, needs one network interface; this guide calls it `enp1s0`)
  - **Ubuntu Server** (target web server)
- **Tailscale** (optional): only needed if teammates reach Kali and EveBox remotely.
- Tested with:
  - Suricata: 8.0.8 RELEASE (system mode)
  - KVM host, sensor and target: Ubuntu 26.04.1 LTS (`resolute`)
  - Attacker: Kali GNU/Linux Rolling 2026.3
  - EveBox: 0.32.0 (rev 0ec10170)
  - Nginx: 1.28.3 (Ubuntu)

### Host setup (one time)

On the KVM host (Ubuntu):

```
sudo apt update
sudo apt install qemu-system-x86 libvirt-daemon-system libvirt-clients bridge-utils virt-manager -y
sudo usermod -aG libvirt,kvm $USER     # log out and back in afterwards
kvm-ok                                  # from the cpu-checker package; confirms KVM acceleration
```

Create the three VMs in `virt-manager` on the `default` network. To start them with the host:

```
sudo virsh autostart Kali-Attacker
sudo virsh autostart Suricata-Sensor
sudo virsh autostart Target-Web
```

## Lab environment

| VM                         | IP                | Role                                                                |
| -------------------------- | ----------------- | ------------------------------------------------------------------- |
| Kali-Attacker              | `192.168.122.12`  | Sends controlled HTTP and ICMP test traffic (curl, ping).           |
| Suricata-Sensor (Ubuntu)   | `192.168.122.57`  | Routes Kali ⇄ target traffic, runs Suricata on `enp1s0` and EveBox. |
| Target-Web (Ubuntu Server) | `192.168.122.250` | Nginx serves the web page on HTTP port 80.                          |

- All three VMs share the libvirt `default` network (`192.168.122.0/24`), with DHCP reservations so their addresses never change.
- Group members reach Kali and EveBox remotely through Tailscale. Tailscale is only for access; attack traffic always uses the `192.168.122.x` addresses.

```
Kali (.12)  ⇄  Suricata sensor (.57)  ⇄  Target (.250)
                     │
               eve.json → EveBox
```

> If your VMs use different addresses, change them everywhere they appear: the reservations (step 3), the routes (step 4), and the rules (see [Changing the target IP](#changing-the-target-ip)).

## Lab setup

### 1. Clone the repository

```
git clone https://github.com/Gaurabpun/csc38000-suricata-ids.git
cd csc38000-suricata-ids
```

### 2. Install the software

On the **sensor**:

```
sudo add-apt-repository ppa:oisf/suricata-stable
sudo apt update
sudo apt install suricata jq
suricata -V
```

Install EveBox on the sensor from its apt repository:

```
sudo apt-get install curl
sudo curl -fsSL https://evebox.org/files/evebox.asc -o /etc/apt/keyrings/evebox.asc
echo "deb [signed-by=/etc/apt/keyrings/evebox.asc] https://evebox.org/files/debian stable main" | sudo tee /etc/apt/sources.list.d/evebox.list
sudo apt-get update
sudo apt-get install evebox
```

On the **target**:

```
sudo apt update
sudo apt install nginx
```

Nginx serves its default page on port 80.

**Optional, for remote access:** install Tailscale on the sensor and on Kali, then sign in with the link it prints:

```
curl -fsSL https://tailscale.com/install.sh | sh
sudo tailscale up
tailscale ip -4
```

On the sensor, also allow EveBox's port in from the Tailscale interface only: `sudo ufw allow in on tailscale0`. On Kali, enable SSH with `sudo systemctl enable --now ssh`.

### 3. Reserve the VM addresses (KVM host)

Find each VM's MAC address on the host:

```
sudo virsh list --all
sudo virsh domiflist <vm-name>
```

Then reserve an address for each one. **The MAC addresses below are placeholders; use your own from `domiflist`.**

```
sudo virsh net-update default add ip-dhcp-host "<host mac='<TARGET_MAC>' name='target-web' ip='192.168.122.250'/>" --live --config
sudo virsh net-update default add ip-dhcp-host "<host mac='<KALI_MAC>' name='kali-attacker' ip='192.168.122.12'/>" --live --config
sudo virsh net-update default add ip-dhcp-host "<host mac='<SENSOR_MAC>' name='suricata-sensor' ip='192.168.122.57'/>" --live --config
```

Restart each VM's networking (or reboot the VM) so it picks up its reserved address.

### 4. Route traffic through the sensor

On the **sensor**, enable forwarding and stop ICMP redirects, which would tell Kali to bypass the sensor:

```
echo -e "net.ipv4.ip_forward=1\nnet.ipv4.conf.all.send_redirects=0\nnet.ipv4.conf.enp1s0.send_redirects=0" | sudo tee /etc/sysctl.d/99-suricata-routing.conf
sudo sysctl --system
```

On **Kali**, send traffic for the target through the sensor. `"Wired connection 1"` is the NetworkManager profile name on our Kali VM; list yours with `nmcli connection show` and use that name instead.

```
sudo nmcli connection modify "Wired connection 1" +ipv4.routes "192.168.122.250/32 192.168.122.57"
sudo nmcli connection up "Wired connection 1"
```

On the **target**, send replies to Kali back through the sensor. Edit the Netplan file (usually `/etc/netplan/50-cloud-init.yaml`; check `ls /etc/netplan`) so the `enp1s0` block looks like this, then run `sudo netplan apply`:

```yaml
network:
  version: 2
  ethernets:
    enp1s0:
      dhcp4: true
      routes:
        - to: 192.168.122.12/32
          via: 192.168.122.57
```

Verify both directions:

```
traceroute 192.168.122.250        # on Kali: hop 1 is 192.168.122.57
ip route get 192.168.122.12       # on the target: "via 192.168.122.57"
```

### 5. Configure, load and validate the rules (sensor)

ET Open is installed with `suricata-update`. Copy our rules next to it:

```
sudo suricata-update
sudo cp local.rules /var/lib/suricata/rules/local.rules
```

Edit `/etc/suricata/suricata.yaml`. Capture on `enp1s0` with AF_PACKET:

```yaml
af-packet:
  - interface: enp1s0
```

List both rule files:

```yaml
default-rule-path: /var/lib/suricata/rules
rule-files:
  - suricata.rules
  - /var/lib/suricata/rules/local.rules
```

Make sure EveBox's input is enabled (this is the default):

```yaml
outputs:
  - eve-log:
      enabled: yes
      filetype: regular
      filename: eve.json
      types:
        - alert
        - http
        - flow
```

Validate, then restart:

```
sudo suricata -T -c /etc/suricata/suricata.yaml -v
sudo systemctl restart suricata
```

After later edits to `local.rules`, you can reload without a restart:

```
sudo suricatasc -c reload-rules
# or, without the socket:
sudo systemctl kill --kill-who=main --signal=SIGUSR2 suricata
```

`suricatasc` only works if the Unix command socket is on. If it can't connect, set this in `suricata.yaml` and restart Suricata once:

```yaml
unix-command:
  enabled: yes
```

Keep a single copy of `local.rules`, in `/var/lib/suricata/rules/`. A second copy elsewhere (for example in `/etc/suricata/rules/`) is easy to edit by mistake and will not be loaded.

### 6. Start EveBox

EveBox runs on the sensor and reads `/var/log/suricata/eve.json`. To try it in the foreground:

```
sudo evebox server --datastore sqlite --disable-authentication --input /var/log/suricata/eve.json --host 0.0.0.0
```

To keep it running across reboots, create a systemd service:

```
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

EveBox listens on port `5636` with a self-signed certificate, so the browser warns about it; proceed anyway. Open `https://<sensor-ip>:5636/` and confirm new events appear.

> `--disable-authentication` and `--host 0.0.0.0` are fine for a closed lab, but anyone who can reach port 5636 can read the alerts. Don't expose it beyond the lab network or Tailscale.

## Running the demo

Archive old alerts in EveBox first, then run these from Kali. The [demo checklist](docs/demo.md) has the rehearsal notes.

| Test                 | Command                                                                 | Expected alert                      |
| -------------------- | ----------------------------------------------------------------------- | ----------------------------------- |
| Baseline             | `curl -i "http://192.168.122.250/"`                                     | None (logged as an HTTP event only) |
| SQL injection        | `curl -i "http://192.168.122.250/?id=1%20UNION%20SELECT%201"`           | 1000381                             |
| XSS                  | `curl -i "http://192.168.122.250/?q=%3Cscript%3Ealert(1)%3C/script%3E"` | 1000382                             |
| Local file inclusion | `curl -i "http://192.168.122.250/?file=/etc/passwd"`                    | 1000385                             |

ET rules may raise extra alerts alongside ours; our SIDs start with `1000`, ET's with `20`.

### Testing every rule

Run the full set from Kali to exercise all 10 signatures:

```
TARGET=192.168.122.250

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

### Results from the final presentation

| Test case                                   | Observed result                                                            |
| ------------------------------------------- | -------------------------------------------------------------------------- |
| `GET /`                                     | HTTP 200. No alert in EveBox; the request appears only as an HTTP event.   |
| `GET /?id=1%20UNION%20SELECT%201`           | HTTP 200. EveBox showed **Possible SQL Injection** (SID `1000381`).        |
| `GET /?q=%3Cscript%3Ealert(1)%3C/script%3E` | HTTP 200. EveBox showed **Possible XSS Attack** (SID `1000382`).           |
| `GET /?file=/etc/passwd`                    | HTTP 200. EveBox showed **Possible Local File Inclusion** (SID `1000385`). |

A server response and a Suricata alert are separate observations: the IDS detects the attempt whether or not the attack succeeds.

## Detection rules

All rules target `192.168.122.250`. HTTP rules use `flow:established,to_server`.

| SID     | Alert                                  | What Suricata checks                         |
| ------- | -------------------------------------- | -------------------------------------------- |
| 1000380 | ICMP Ping Detected                     | ICMP echo request                            |
| 1000381 | Possible SQL Injection                 | `UNION SELECT` in the normalized URI         |
| 1000382 | Possible XSS Attack                    | `<script` in the normalized URI              |
| 1000383 | Possible Directory Traversal           | `../` in the raw URI                         |
| 1000384 | Possible Command Injection             | `;whoami` in the URI                         |
| 1000385 | Possible Local File Inclusion          | `/etc/passwd` in the URI                     |
| 1000389 | Possible SQL Injection in Request Body | `UNION ... SELECT` in the request body       |
| 1000390 | Possible XSS in Request Body           | `<script` or `%3cscript` in the request body |
| 1000391 | Possible Encoded Directory Traversal   | `%2e%2e%2f` in the raw URI                   |
| 1000392 | Sensitive Environment File Requested   | Request for `/.env`                          |

### Changing the target IP

The rules are hard-coded to `192.168.122.250`. If your target uses a different address, replace it before copying the file to the sensor:

```
sed -i 's/192\.168\.122\.250/YOUR_TARGET_IP/g' local.rules
```

## Reading the results

| Evidence                | What it tells you                                                                                                      |
| ----------------------- | ---------------------------------------------------------------------------------------------------------------------- |
| EveBox Inbox            | Alerts with message, SID, source and destination.                                                                      |
| EveBox Events           | Non-alert HTTP and flow records, e.g. the baseline request.                                                            |
| `eve.json` flow records | `pkts_toserver` and `pkts_toclient` both above zero confirm symmetric routing; `"alerted": true` shows a rule matched. |

## Repository layout

| Path                              | Contents                                                     |
| --------------------------------- | ------------------------------------------------------------ |
| [local.rules](local.rules)        | Our 10 Suricata signatures.                                  |
| [docs/demo.md](docs/demo.md)      | Rehearsal and presentation checklist.                        |
| [.gitignore](.gitignore)          | Excludes logs, `*.log` files, and editor and macOS metadata. |

## Troubleshooting

| Symptom                                      | What to check                                                                                                                         |
| -------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------- |
| Homepage fails to load                       | Nginx is running on the target, and Kali uses `192.168.122.250:80`.                                                                   |
| Request works but no alert                   | Run `traceroute 192.168.122.250` from Kali: the sensor must be hop 1. Confirm `suricata -T` loads `local.rules` with no failed rules. |
| Flow records show `pkts_toclient: 0`         | Return traffic bypasses the sensor: check the target's route to `192.168.122.12`.                                                     |
| Traversal rule doesn't fire                  | Use `curl --path-as-is`, otherwise curl removes `../` before sending.                                                                 |
| Nothing appears when using a `100.x` address | That's Tailscale, which bypasses the sensor. Always attack `192.168.122.250`.                                                         |
| Alert in `eve.json` but not in EveBox        | Check EveBox's input path and its time filter.                                                                                        |

## Project presentation

[CSC 38000 Group G final presentation](https://docs.google.com/presentation/d/1jX6EA32kF4djVq_BWv1ZcvbbwN2NDFwUrm0LvM6H_iA/edit)
