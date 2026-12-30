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
| `signIn` | Only for a service with a sign-in of its own: the paths where auth.coolthings.fyi sends people back, such as [/auth/callback]. The platform registers its address in auth and gives it PUBLIC_URL, OIDC_ISSUER, OIDC_CLIENT_ID, OIDC_CLIENT_SECRET. |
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

Domains, values of variables, memory, the number of copies and the upload limit are set in the platform, not here. So are the variables a service can start without: give the owner their names.

## What the platform promises

- A service gets 512 MiB of memory and one copy unless the owner changes it. A process that takes more is killed. Images are `linux/amd64`.
- Services of a product reach each other at `http://<service>:<port>`. Other products cannot reach them, and stage and prod cannot reach each other. There is no address on the internet until the owner opens one. A service can call the internet, but not private networks.
- An address belongs to one service. If another one answers some of its paths, such as an API next to a site, list them in `routes` of the service with the address.
- The address of the visitor is in the header `CF-Connecting-IP`. `X-Forwarded-For` names only proxies: a limit that counts by it takes all visitors for one.
- A request can carry up to 10 MB. The owner can change that for each service, up to 100 MB: tell him what yours needs. A larger one gets 413 and does not reach the service. Send bigger files in parts. The service gets a request once all of it has arrived, so it cannot follow an upload.
- One address can have 200 requests open at a time, streams and WebSockets included. An office, or a server that calls you, is one address. The next request gets 429. Do not hold more than a few connections open from one page.
- The old version works until the new one answers on `health`. With `storage` or `single` it stops first, so there is a pause. If the new one does not start, the pause can be longer than `startTimeout`: the platform has to notice that, and the old one has to start again.
- Services are not updated at the same moment: an old `api` can work with a new `web` for a while.
- A new version that does not start is replaced by the one before, if there is one. **The database does not go back:** the version before has to work with the new schema. Add first, remove in a later release.
- `preDeploy` can run more than once for the same commit, also when nobody asked: for example, the server restarted in the middle of a release. Write it so that it can be cut off at any point and run again. Tools that keep a list of finished migrations do this if each migration is one transaction.
- A request that gets no byte of an answer for 2 minutes ends with an error. Stream a long answer and send something every 30 seconds, or do the work in the background.
- WebSocket needs no setting. Send a ping every 30 seconds, because a silent connection can be closed on the way, and connect again when it closes: every release closes the connections of the old version.
- An app can start before its database: wait, or exit and be started again.
- A worker has no `health`. It counts as running after 30 seconds without a crash. If it crashes later, the release stays.
- The log of a service is what it writes to stdout and stderr. It is in the platform, for people the owner gave access to the product. A log in a file is seen by nobody: there is no shell in a running container.
- A product that already runs somewhere else can bring its data. Mark the keys that have to stay the same as `required`, not `generate`, and ask the owner to move the files and the database.

## Sign-in

People sign in at `auth.coolthings.fyi`. Whom an address lets in, the owner decides in the platform. Do not write a sign-in with passwords of your own.

### The product has no sign-in of its own

Write nothing about it, neither in the code nor in `deploy.yaml`. The owner closes the address, and then only the team gets in.

- Who came is in the headers `X-Auth-Request-User`, a number that never changes for this person, and `X-Auth-Request-Email`. The platform sets them and removes the ones that a visitor sends. On an open address they are missing: nobody has signed in.
- Paths under `/oauth2` belong to the platform there. `/oauth2/userinfo` tells your page who has signed in, and a link to `/oauth2/sign_out?rd=/` signs them out.
- The whole address is closed, the paths in `routes` too. A webhook needs a service of its own with an address that the owner leaves open, and that service checks who calls.
- Without a sign-in a page leads to `auth` with 302, and a request with `Accept: application/json` gets 401. Send that header with every `fetch` and reload the page on 401: the person signs in and comes back. If a WebSocket does not open, ask with such a `fetch` first, because a release closes connections too.
- Calls between the services of the product go past the sign-in and have no such headers. Pass on who it is about yourself.

### The product signs people in by itself

Only when people outside the team come in, or when the product gives access to programs, such as an MCP server. List the exact paths where `auth` sends people back:

```yaml
services:
  web:
    build: .
    port: 3000
    health: /health
    signIn: [/auth/callback]
```

- The service gets `PUBLIC_URL`, which is `https://<address>` without a slash at the end, `OIDC_ISSUER`, `OIDC_CLIENT_ID` and `OIDC_CLIENT_SECRET`. The address where people come back is `PUBLIC_URL` and one of the paths. When the owner changes the address, the platform starts the service again with the new values.
- It is a usual OpenID Connect client. The settings are at `<OIDC_ISSUER>/.well-known/openid-configuration`: authorization code with PKCE S256, the secret as HTTP Basic, scopes `openid email profile`, and `offline_access` for a refresh token.
- Know a person by `sub`, not by email. It is the number from `X-Auth-Request-User`, the same on stage and in prod.
- **Nobody else checks who comes.** Every service at this address has to check the sign-in itself, also the ones in `routes`. With `signIn` and paths of its own such a service gets the same client. Without it, it gets no variables and checks a session that the other service has signed, with a key they share through `from`.
- `auth` turns away whoever the owner does not let in. How long a session lasts after that is up to the product: keep it short, or ask `auth` again with the refresh token.
- Cloudflare stands in front and keeps copies of files such as PDF, CSV and images. Send `Cache-Control: private` with everything that not everyone may see.
- To sign out, send people to `end_session_endpoint` with `client_id` and with `post_logout_redirect_uri` set to `PUBLIC_URL` and `/`.
- `auth` does not know localhost. Locally, set `OIDC_ISSUER` to a test server, and try the real sign-in on stage.
- A program without a browser cannot sign in at `auth`. The product gives it a token of its own, which a person makes after signing in.

The first release waits until the owner has chosen the address and who can sign in. Unless he says otherwise, that is only the team. If the product is for other people, tell him to let in anyone with an account.

No release opens an address that is closed. If you add `signIn` there later, the owner opens it when he has seen that it works. If you remove the last one, the release waits for his yes, and the platform closes the address for everyone but the team.

## `ct`

```sh
mise settings set github.credential_command "gh auth token"  # once: the repository is private
mise use -g 'github:CoolThingsInc/ct[minimum_release_age=0s]'  # 0s: without the day mise waits before it takes a new release
ct login  # a person allows it in the browser, for 30 days
```

| Command | What it does |
| --- | --- |
| `ct check` | Says what is wrong in `deploy.yaml`, before the push |
| `ct wait` | After the push, waits until the commit runs. If the release failed, it says why and shows the last lines of what did not start |
| `ct logs <service> --env stage` | The last lines a service wrote |
| `ct promote <commit>` | Releases the commit to prod. Only when the owner has told you to |

`ct wait` ends with 0 when the commit runs, 1 when it failed, 3 when it waits for the owner and 4 when 15 minutes were not enough.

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
