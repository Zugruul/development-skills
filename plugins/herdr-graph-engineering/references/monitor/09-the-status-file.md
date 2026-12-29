## The status file

`<git common dir>/herdr-graph/M-status.json` holds, per probe, its last value, state, time and stage; each finding with its round, tier, route, note and what was done; and the inbox of messages. `monitor.sh status --monitor M` prints it. `view.json` carries a summary in the lane's `monitor` field (probes by state, stages, open findings), and the panel's watching line shows it: `watching: <targets> · probes 2 ok, 1 fail · 1 open finding`.

