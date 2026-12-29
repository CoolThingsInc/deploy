# Deploying a product

Push to `main`. The images are built, tested and then run on stage by themselves. In prod the same images run after the owner confirms this commit. The owner can also connect a product without stage, for example a bot that has only one token: then every build waits for the owner. The check **CoolThings** on the commit says how it ended and what to do.

A product needs two files. The owner of the platform gives it access to the repository once.

## 1. `.github/workflows/deploy.yml`

```yaml
name: Deploy
on: {push: {branches: [main]}, pull_request: {}}
permissions: {contents: read, packages: write}
jobs:
  deploy:
    uses: CoolThingsInc/deploy/.github/workflows/build.yml@v1.0.0
    with: {test: mise run test}
```

`test` is a shell command that runs once in the root of the repository, after the images are built. Put your own there. Without `with` nothing is tested. `TEST_IMAGES` holds the local images as JSON, by service. If all services share one image, it is also in `TEST_IMAGE`. The images that pass are the ones that run. A pull request is built and tested, and nothing is published.

## 2. `deploy.yaml`

A web app needs only `build`, `port` and `health`. With a database, migrations and a worker:

```yaml
# yaml-language-server: $schema=https://deploy.coolthings.fyi/v1.json
preDeploy:
  service: api
  command: [bun, run, migrate]
services:
  api:
    build: .
    port: 3000
    health: /health
    database: postgres
    env:
      STRIPE_KEY: {required: true}
      SESSION_SECRET: {generate: true}
  worker:
    build: .
    command: [bun, run, worker]
    database: postgres
    env:
      SESSION_SECRET: {from: api}
```

The first line gives hints in the editor, from https://deploy.coolthings.fyi/v1.json. It does not see everything, such as a service that nobody declared. The check on the commit does.

### The file

| Field | Rule |
| --- | --- |
| `version` | 1 if omitted. |
| `preDeploy` | Runs before a new version starts, for example migrations: on every push, promote and retry, never on a rollback. The same commit can run it more than once, so a second run must do no harm. The old version works meanwhile. If it fails, the old version stays. Ten minutes at most. |
| `services` | Everything the product runs, by name. A new name means a new service with an empty folder. |

### A service

| Field | Rule |
| --- | --- |
| `build` | Folder with the Dockerfile, or an object. Services with the same build run the same image. |
| `image` | A ready image instead of build, pinned with its digest. |
| `command` | Replaces CMD of the image and keeps its ENTRYPOINT. One word per item, no shell. |
| `port` | The port the service listens on, also given to it as PORT. Other services reach it at http://<service>:<port>. Leave it out for a worker. |
| `health` | Path that answers 200 by itself, without a redirect, when the service is ready, or an object. Required together with build and port. |
| `routes` | Paths of the address of this service that other services answer, by service: {api: [/mcp, /files/*]}. A path is exact, and /files/* is /files and everything below it. The rest stays here. The address itself is set in the platform. |
| `startTimeout` | Seconds to wait for health, from 10 to 180. 120 if omitted. |
| `stopTimeout` | Seconds between SIGTERM and the end of the process. 30 if omitted. |
| `single` | Never two copies at once: an update stops the old one first. For a Telegram bot, for example. |
| `schedule` | Runs the service at these times in UTC instead of all the time. It has to end within an hour. A run is skipped while the last one goes on. Off on stage until the owner turns it on. |
| `database` | Gives the service a database, with its address in DATABASE_URL. Services of a product share one. It is copied every hour. Removing the line leaves the database and its data alone. |
| `storage` | Folder that survives restarts and updates. Any user of the container can write to it. It is copied every hour, SQLite files too. Everything else in the container is lost. The service then runs as one copy. |
| `env` | Where the variables come from that the service cannot start without. Never values. |

### `build` as an object

| Field | Rule |
| --- | --- |
| `context` | Folder with everything the Dockerfile copies. The root of the repository if omitted. |
| `dockerfile` | Path of the Dockerfile inside context. Dockerfile if omitted. |
| `target` | Stage of the Dockerfile to build. |
| `args` | Build arguments. Never secrets: they stay in the image. Stage and prod run the same image, so they get the same values. |

### `health` as an object

| Field | Rule |
| --- | --- |
| `path` | Answers 200 by itself, without a redirect, when the service is ready. |
| `port` | The port that answers, if it is not the port of the service. It gets no address, and other products and the internet cannot reach it. |

### `env`

| Source | What it means |
| --- | --- |
| `{required: true}` | The owner enters it in the platform, and the release waits for it. |
| `{generate: true}` | The platform makes it up once for each environment: 32 random bytes as base64url. Releases and rollbacks never change it. |
| `{from: <service>}` | The value the variable of the same name has in this service, where it is required or generated. |

Domains, values of variables, memory and the number of copies are set in the platform, not here. So are the variables a service can start without: give the owner their names.

## What the platform promises

- A service gets 512 MiB of memory and one copy unless the owner changes it. A process that takes more is killed. Images are `linux/amd64`.
- Services of a product reach each other at `http://<service>:<port>`. Other products cannot reach them, and stage and prod cannot reach each other. There is no address on the internet until the owner opens one. A service can call the internet, but not private networks.
- An address belongs to one service. If another one answers some of its paths, such as an API next to a site, list them in `routes` of the service with the address.
- The address of the visitor is in the header `CF-Connecting-IP`. `X-Forwarded-For` names only proxies: a limit that counts by it takes all visitors for one.
- The old version works until the new one answers on `health`. With `storage` or `single` it stops first, so there is a pause. If the new one does not start, the pause can be longer than `startTimeout`: the platform has to notice that, and the old one has to start again.
- Services are not updated at the same moment: an old `api` can work with a new `web` for a while.
- A new version that does not start is replaced by the one before, if there is one. **The database does not go back:** the version before has to work with the new schema. Add first, remove in a later release.
- `preDeploy` can run more than once for the same commit, also when nobody asked: for example, the server restarted in the middle of a release. Write it so that it can be cut off at any point and run again. Tools that keep a list of finished migrations do this if each migration is one transaction.
- The owner can close an address with a password. The header `Authorization` then belongs to that password: a request with a token of your own in it gets 401, and your service never sees the header. For a sign-in of your own, use a cookie or another header.
- A request that gets no byte of an answer for 2 minutes ends with an error. Stream a long answer and send something every 30 seconds, or do the work in the background.
- WebSocket needs no setting. Send a ping every 30 seconds, because a silent connection can be closed on the way, and connect again when it closes: every release closes the connections of the old version.
- An app can start before its database: wait, or exit and be started again.
- A worker has no `health`. It counts as running after 30 seconds without a crash. If it crashes later, the release stays.
- The log of a service is what it writes to stdout and stderr. It is in the platform, for people the owner gave access to the product. A log in a file is seen by nobody: there is no shell in a running container.
- A product that already runs somewhere else can bring its data. Mark the keys that have to stay the same as `required`, not `generate`, and ask the owner to move the files and the database.

## What the check says

| It says | What to do |
| --- | --- |
| Building, Starting | Wait |
| Runs on stage | Try it there, then ask the owner to promote this commit |
| Runs in prod | Done |
| Needs owner input | Send the check to an owner |
| deploy.yaml is not valid | Fix the marked lines |
| No build, The build failed | Open the run in Actions. `[skip ci]` in the message of a commit stops the build too |
| Release failed | Check the failing service, the cause and which version is live |
| Not confirmed | Ask an owner to verify the live version before pushing again |
| Not released | Automatic release blocked. Check the reason with an owner |
| Superseded | Check the replacement commit. It may still fail |
| No check after 2 minutes | If a newer commit came right after this one, look at that one. Otherwise the platform has no access to the repository or is down: ask the owner |

```sh
gh api "repos/{owner}/{repo}/commits/$(git rev-parse HEAD)/check-runs?check_name=CoolThings&app_id=6405026&filter=all" --jq '.check_runs[0] | [.status, .conclusion, .external_id, .output.title] | @tsv'
```
