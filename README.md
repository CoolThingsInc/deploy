# Shared build

Products of CoolThings build, test and publish their images with [build.yml](.github/workflows/build.yml). [How to deploy a product](https://deploy.coolthings.fyi).

## Updates

A product names a version: `build.yml@v1.0.0`. If it already uses Renovate, newer ones come as pull requests by themselves. If not, add `renovate.json`. **It turns off all other updates**, so do not add it to a configuration of your own:

```json
{"extends": ["github>CoolThingsInc/deploy"]}
```

## Release a version

**Settings → General → Releases → Enable release immutability** has to be on: then nobody can move a tag that products use.

1. Merge the change to `main` and wait for **Check**.
2. Raise the last number for a fix, the middle one for something new. A change that breaks a product that works today raises the first.
3. `gh release create v1.0.1 --generate-notes`

A bad version stays. Release the next one.

## The page of rules

`docs/` is https://deploy.coolthings.fyi: the rules, the skill for agents, `llms.txt` and the schema of `deploy.yaml`. All of it is generated, do not edit it by hand. **Settings → Pages** publishes `docs` of `main` as it is: `.nojekyll` keeps Jekyll away from it.

## Check a change

`bash test/plan.sh` needs `bash` 5, `yq` 4 and `jq` 1.7. It runs the step that reads `deploy.yaml` against correct and wrong files.
