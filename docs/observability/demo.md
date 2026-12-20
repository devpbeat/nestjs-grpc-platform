# Show a live demo

`make demo` sends about one synthetic report per second and shows the result on the dashboard.
`make demo-public` does the same and prints a link that anyone can open.

## Quick path

Set everything up once:

```bash
make up postgres temporal worker router intake monitoring
```

Then:

```bash
make demo          # http://localhost:3300
make demo-public   # also needs cloudflared: brew install cloudflared
```

Give it two minutes to fill the charts. Ctrl+C stops the traffic and the link.

## What to show

| Do this | Watch this |
|---|---|
| Open "Traces" at the top right and select a trace ID | One report, step by step, with the failed match and its retry |
| Nothing, let it run | Every patient match fails once and is retried, yet "failed" workflows stay at zero |
| `kubectl --context kind-paved-road -n dev scale deployment/referral-worker --replicas=0` | "Workers running" turns red. After a minute an alert fires. Intake still accepts reports |
| The same with `--replicas=1` | The waiting reports finish. None was lost |

## About the public link

- It works only while the command runs and your computer is awake. Each run gives a new address.
- Visitors can look but not change anything. The script checks this before it opens the link.
- Visitors can query all metrics and [traces](tracing.md), not only those on a dashboard. Neither holds
  patient data, but traces show report IDs.
- Only Grafana is reachable. Intake and Temporal stay private.
- After `make analytics`, visitors can also send SQL to the pipeline database through Grafana. They can
  only read aggregates, but a heavy query can [disturb Postgres](analytics.md#what-a-visitor-can-do).
  Remove that access before you share the link with people you do not know.
- It uses a [Cloudflare quick tunnel](https://developers.cloudflare.com/tunnel/get-started/quick-tunnels/),
  which is free, needs no account and is meant for tests. It has no uptime guarantee.

GitHub Pages cannot host this demo. It only serves files, and the demo needs a running cluster.
