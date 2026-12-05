# Live demo checklist

On the Ubuntu VM, start the local HTTP server and Suricata. Open the alert log before sending requests.

| Request path | Expected server response | Expected custom alert |
| --- | --- | --- |
| `/normal` | Normal demo page | None |
| `/ids-demo` | Group G test page | IDS demo request detected |

Show the rule, send both requests, and point out the alert message and rule ID `1000001`. Record the actual results after the rehearsal.