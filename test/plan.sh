#!/usr/bin/env bash
# Runs the step of build.yml that reads deploy.yaml against files that products may write.
set -euo pipefail
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
yq '.jobs.candidate.steps[] | select(.name == "Read deploy.yaml") | .run' .github/workflows/build.yml > "$tmp/step.sh"
[[ -s $tmp/step.sh ]]
failed=0

# try NAME EXPECTED YAML [Dockerfile...]: EXPECTED is a part of the error, or of the plan as JSON after "ok:".
try() {
    local name=$1 expected=$2 yaml=$3 path output status=0
    shift 3
    rm -rf "$tmp/repo" "$tmp/runner"
    mkdir -p "$tmp/repo" "$tmp/runner"
    for path in "$@"; do
        mkdir -p "$tmp/repo/$(dirname "$path")"
        echo 'FROM scratch' > "$tmp/repo/$path"
    done
    [[ $yaml == none ]] || printf '%s\n' "$yaml" > "$tmp/repo/deploy.yaml"
    output=$(cd "$tmp/repo" && GITHUB_REPOSITORY=CoolThingsInc/Shop GITHUB_SHA=abc GITHUB_SERVER_URL=https://github.com RUNNER_TEMP=$tmp/runner \
        bash --noprofile --norc -eo pipefail "$tmp/step.sh" 2>&1) || status=$?
    if [[ $expected == ok:* ]]; then
        output=$(jq -c '.target | map_values([.context, .dockerfile, .target, .args, .tags])' "$tmp/runner/bake.json" 2>&1) || true
        [[ $status == 0 && $output == *"${expected#ok:}"* ]] && return
    elif [[ $status == 1 && $output == *"::error file=deploy.yaml::"*"$expected"* && $output != *$'\n'* ]]; then
        return
    fi
    echo "$name: exit $status, $output"
    failed=1
}

try 'root' 'ok:{"web":[".","Dockerfile",null,{},["ghcr.io/coolthingsinc/shop/web:abc"]]}' 'services: {web: {build: .}}' Dockerfile
try 'one build for two services' 'ok:{"api":["back","Dockerfile",null,{},["ghcr.io/coolthingsinc/shop/api:abc","ghcr.io/coolthingsinc/shop/worker:abc"]]}' \
    'services: {api: {build: back}, worker: {build: {dockerfile: Dockerfile, context: back}}, redis: {image: x}}' back/Dockerfile
# shellcheck disable=SC2016
try 'every field, and Bake leaves the values alone' 'ok:{"web":[".","apps/Web/Dockerfile","run",{"A":"$${HOME} %%{if} $x"}' \
    'services: {web: {build: {context: ., dockerfile: apps/Web/Dockerfile, target: run, args: {A: "${HOME} %{if} $x"}}}}' apps/Web/Dockerfile
try 'two stages of one file' 'ok:"b":[".","Dockerfile","b"' 'services: {a: {build: {target: a}}, b: {build: {target: b}}}' Dockerfile
try 'hidden folder' 'ok:.docker' 'services: {a: {build: .docker}}' .docker/Dockerfile

try 'no file' 'has no deploy.yaml' none
try 'broken YAML' 'not valid YAML' 'services: ['
try 'two documents' 'exactly one YAML document' $'services: {a: {build: .}}\n---\nservices: {b: {build: .}}' Dockerfile
for yaml in '' '[a]' 'services: [a]' 'services:'; do try "nothing in '$yaml'" 'services must list' "$yaml"; done
try 'only ready images' 'No service has a build' 'services: {a: {image: x}}'
for path in ../x a/../b ./web web/ /etc '"x y"' https://github.com/a/b '"x\n::warning::hi"'; do
    try "build $path" 'must be . or a folder' "services: {a: {build: $path}}"
done
for value in 5 '' '[a]'; do try "build '$value'" 'must be a folder or an object' "services: {a: {build: $value}}"; done
try 'a field of a later version' 'does not know it' 'services: {a: {build: {secrets: [X]}}}' Dockerfile
for args in '{A: 1}' '{A-B: x}' '[A]' "{$(printf 'A%.0s' {1..129}): x}"; do try "args $args" 'must map names to strings' "services: {a: {build: {args: $args}}}" Dockerfile; done
try 'stage' 'must be the name of a stage' 'services: {a: {build: {target: a b}}}' Dockerfile
try 'Dockerfile outside' 'inside the build folder' 'services: {a: {build: {dockerfile: ../Dockerfile}}}' Dockerfile
try 'name of a service' 'is not a name of a service' 'services: {Web_1: {build: .}}' Dockerfile
try 'no Dockerfile' 'there is no web/Dockerfile' 'services: {a: {build: web}}'

exit "$failed"
