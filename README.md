# Group G Suricata IDS

CSC 38000 Computer Security project. Our team will run Suricata on Linux and demonstrate that a custom signature generates an alert for matching HTTP traffic.

## Project files

- `local.rules` will hold the team's custom Suricata rules.
- `site/` contains two pages for the local HTTP test server.
- `docs/demo.md` has the rehearsal and presentation checklist.
- `logs/` is created on the Ubuntu VM when the demo is set up.

## Team handoff

1. The VM host sets up Ubuntu and records the Suricata installation and startup steps here.
2. The rules owner adds and validates the team's rule in `local.rules`.
3. The testing owner starts the local HTTP server and verifies both requests.
4. The presentation owner records the results and rehearses the demo with the team.

The first milestone is for both pages to load and for only the matching request to trigger the custom alert.
