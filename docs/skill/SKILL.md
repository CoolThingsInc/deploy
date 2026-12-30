---
name: coolthings-deploy
description: Release a product on the CoolThings platform with ct. Use after a push to main, when a release failed, to read the logs of a running service, before a change of deploy.yaml or of the deploy workflow, and when the owner asks to release to prod or to roll back.
---

# Releasing a CoolThings product

`ct` says what the platform did with a commit. What goes into `deploy.yaml`, and what a service can count on, is in [the rules](https://deploy.coolthings.fyi/index.md). Read them before you change either.

## After every change

1. If you changed `deploy.yaml`, run `ct check`.
2. Push to `main`.
3. Run `ct wait`. It ends when the platform is done with the commit:

| Exit code | What it means | What to do |
| --- | --- | --- |
| 0 | The commit runs | Try it there and tell the owner |
| 1 | It failed | Read the reason and the last lines under it, fix the cause and push again |
| 3 | It waits for the owner | Tell him what it says, word for word |
| 4 | 15 minutes were not enough | Run it again |

`ct logs <service> --env stage` shows more of what a service wrote. `ct status` shows what runs where.

## Only when the owner says so

- `ct promote <commit> --yes` releases the commit to prod.
- `ct rollback <commit> --env prod --yes` goes back to an earlier release. The database does not go back.
- `ct env set NAME --service <service> --env prod --yes < file` changes a variable, and what uses it restarts. Never print a value and never commit it.

## If there is no `ct`

```sh
mise settings set github.credential_command "gh auth token"  # once: the repository is private
mise use -g 'github:CoolThingsInc/ct[minimum_release_age=0s]'  # 0s: without the day mise waits before it takes a new release
```

`ct login` needs a person. Ask the owner to run it and to allow it in the browser: it lasts 30 days. `ct` works only inside the VPN.

`ct --help` has the rest. With `--json` every command answers with one object.
