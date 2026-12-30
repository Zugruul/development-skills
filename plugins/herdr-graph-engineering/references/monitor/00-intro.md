# Monitor lanes

A monitor lane watches anything that can be read and reports to the orchestrator what happened. It only reads, and the read-only guard enforces that in code. Pattern `patterns/monitor.yaml`, role `roles/monitor.md`, facts and writes `scripts/monitor.sh`, guard and mask `scripts/src/probe.sh`, stream feeders `scripts/feeder.sh`.

Until the data rules of this computer are set, a probe, a `cmd` target or a feeder that reads an outside system (`mcp:`, `http:` or `page:` of an outside host, a `cmd:` of a built-in vendor or an outside URL) is refused ([Data rules](data-rules/05-the-block-before-setup.md#the-block-before-setup)).

