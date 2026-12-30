## Its name

A monitor lane is named `monitor-<slug>`, for example `monitor-deploy` (`references/router.md`, "3. Lane name"). `lane.sh new --pattern monitor` warns about another name and keeps it: the user may choose. The session monitor is `monitor-session-<session>`. `lane.sh rename` moves a monitor lane's own files with it: the status file (probes, findings, inbox), the findings file, the default probes file and the reads folder (`reads/<lane>/`, below). Its targets, until and session settings move with the lane file and the session file.

