## The engine

- A monitor lane in MONITORING is watching: no stuck timer, no "push your finished commit" ping, no stuck question. Between checks its agent may show `done` in Herdr; the view does not call that "stopped without a RESULT line".
- Each tick runs `monitor.sh until`. When every target met its until, the agent gets one prompt per run for its final report (`monitor.sh report-now --final`, noted "final report asked"). Its pass with the report file is recorded, and the lane moves to DONE.
- It is never closed by itself, even with auto-close on: the user closes it.
- In MONITORING the engine runs only what a monitor needs: records results, asks for the final report, starts its node, prunes, and the monitor stuck rule. Never a ready step, a merge-base line, auto-merge or the generic stuck rule.

