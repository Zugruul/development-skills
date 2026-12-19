# Final report: set up the build cache on the shared runner

## What changed

The task changed 4 files and installed 1 package. Each row gives the size and the place.

| File | Size | Where |
|---|---|---|
| `cache.toml` | 2 KB | the runner's config folder |
| `build.sh` | 6 KB | the repository root |
| `ci.yml` | 3 KB | `.ci/` |
| `README.md` | 9 KB | the repository root |

| Package | Version | Installed by |
| --- | ---: | :--- |
| cache-daemon | 1.4.2 | the package manager |

- The cache folder moved to the data disk,
  so the system disk keeps 20 GB free.
- The old cache stays as a backup:
  - `cache.bak` holds the last 7 days.
  - It is removed after 14 days,
    by the clean-up job.
- The build script reads the new setting **before** it starts.

## Outcome

The build cache works: a repeat build takes **48 s** instead of 6 min, as the verify step found.

## How it was checked

1. A clean build ran once and filled the cache.
2. A second build ran with no change
   and used the cache for every step.
3. The verify step compared both logs:
   1. Step times went down.
   2. No step rebuilt from scratch.

| Build | Time | Cache hits |
|---|---|---|
| first | 6 min | 0 |
| second | 48 s | 212 |
| third | 51 s | 212 |

> The verify step ran on the shared runner, not on a laptop.
> Its log is in the lane's reports.

## Undo list

Undo in this order:

1. Stop the daemon: `systemctl stop cache-daemon`.
2. Restore the old setting from `cache.toml.bak`.
3. Remove the package:

```bash
sudo apt-get remove cache-daemon
rm -rf /srv/cache
```

| Step | Undoes | Takes |
|---|---|---|
| 1 | the daemon | 1 s |
| 2 | the setting | 1 s |
| 3 | the package | 10 s |

## Guide: how the cache works

The cache keys each step by the hash of its inputs. See [the cache docs](https://example.com/docs/cache) for the full rules.

### Keys

| Input | In the key |
|---|---|
| source files | yes |
| tool versions | yes |
| the time | no |

### Limits

- The cache holds at most 50 GB.
- An entry not read for 30 days is removed.

| Limit | Value |
|---|---|
| size | 50 GB |
| age | 30 days |

### Paste file: runner config

Paste this into the runner's config when you set up a second runner.

```toml
[cache]
dir = "/srv/cache"
max_size = "50G"
max_age = "30d"
compress = true
level = 3
workers = 4
log = "info"
log_file = "/var/log/cache.log"
socket = "/run/cache.sock"
user = "cache"
group = "cache"
umask = "0027"
retry = 3
timeout = "30s"
```

## Costs

| Item | Before | After |
|---|---|---|
| build minutes per day | 180 | 40 |
| disk use | 0 GB | 31 GB |

| Month | Runner hours |
|---|---|
| last month | 92 |
| this month | 21 |

## What you must still do

1. [USER] Approve the disk quota for the data disk:
   only an account owner can raise it.
2. [ADMIN] Add the second runner to the cache group.
3. Read the cost table above and say if the trade is fine.

## Action items
- [user] decision | Approve the disk quota | only an account owner can | -
- [agent] task | Set up the second runner | the config is ready | -
