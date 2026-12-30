## Watched set and report on demand

- `monitor.sh targets --monitor M --set "a, b, https://.../pull/7"` replaces the watched set (`lane.sh set --key targets`). The node brief changes with it; the panel shows `watching: <targets>`; the monitor reads the current set each check.
- `monitor.sh until --monitor M --set COND` replaces the until (`lane.sh set --key until`).
- `monitor.sh report-now --monitor M` asks the agent for a report at once.
- On a DONE lane, `targets --set`, `until --set` and `report-now` restart it (below).

