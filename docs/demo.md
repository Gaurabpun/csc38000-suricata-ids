# Live demo checklist

On the Ubuntu VM, start the local HTTP server and Suricata. Open the alert log before sending requests.

| Request path | Expected server response | Expected custom alert |
|--------------| --- | --- |
| /normal      | Normal demo page | None |
| /ids-demo    | Group G test page | Group G test request detected |

Show the rule, send both requests, and point out the message and rule ID in the matching alert. Record the actual results after the rehearsal.
