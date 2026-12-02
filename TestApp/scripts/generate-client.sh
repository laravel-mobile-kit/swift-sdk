#!/usr/bin/env bash
#
# Generates the Swift client for the fixture the way an app would: Scramble
# describes the running Laravel application, and swift-openapi-generator writes
# the client from that description.
#
#   TestApp/scripts/generate-client.sh                    # re-export the document, rewrite the client
#   TestApp/scripts/generate-client.sh --check            # fail if either is out of date
#   TestApp/scripts/generate-client.sh --offline          # rewrite the client from the recorded document
#   TestApp/scripts/generate-client.sh --offline --check  # fail if the client does not match it
#
# Without --offline this builds on a fixture made by build-app.sh; APP_DIR
# selects another one. The generator is the version pinned in Tools/, and its
# configuration sits next to the recorded document.

set -euo pipefail

TESTAPP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REPO_DIR="$(cd "$TESTAPP_DIR/.." && pwd)"
APP_DIR="${APP_DIR:-$TESTAPP_DIR/.laravel}"
TESTS_DIR="$REPO_DIR/Tests/LaravelMobileKitGeneratedClientTests"
CLIENT_DIR="$TESTS_DIR/Generated"
RECORDED_SPEC="$TESTS_DIR/openapi.json"
CONFIG="$TESTS_DIR/openapi-generator-config.yaml"

check=false
offline=false
for arg in "$@"; do
    case "$arg" in
        --check) check=true ;;
        --offline) offline=true ;;
        *) echo "error: unknown option $arg" >&2; exit 2 ;;
    esac
done

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT

spec="$RECORDED_SPEC"
if [[ "$offline" == false ]]; then
    if [[ ! -f "$APP_DIR/artisan" ]]; then
        echo "error: no fixture in $APP_DIR; run TestApp/scripts/build-app.sh first" >&2
        exit 1
    fi
    if [[ ! -d "$APP_DIR/vendor/dedoc/scramble" ]]; then
        echo "==> Installing Scramble into the fixture"
        composer require --dev --no-interaction --quiet --working-dir="$APP_DIR" 'dedoc/scramble:^0.13'
    fi
    spec="$work/openapi.json"
    # Scramble writes APP_URL into the document's server URL, and from there it
    # reaches the generated Servers; pinning it keeps the output the same on
    # every machine. It is where serve.sh serves the fixture.
    APP_URL=http://localhost:8000 php "$APP_DIR/artisan" scramble:export --path="$spec" >/dev/null
fi

mkdir -p "$work/client"
# The generator reports its configuration on stderr; show it only on failure.
if ! swift run --quiet --package-path "$REPO_DIR/Tools" swift-openapi-generator generate "$spec" \
    --config "$CONFIG" \
    --output-directory "$work/client" >"$work/generator.log" 2>&1; then
    cat "$work/generator.log" >&2
    exit 1
fi

if [[ "$check" == true ]]; then
    status=0
    if [[ "$offline" == false ]] && ! diff -u "$RECORDED_SPEC" "$spec"; then
        echo "error: the recorded OpenAPI document is out of date; run TestApp/scripts/generate-client.sh" >&2
        status=1
    fi
    if ! diff -ru "$CLIENT_DIR" "$work/client"; then
        echo "error: the generated client is out of date; run TestApp/scripts/generate-client.sh" >&2
        status=1
    fi
    exit "$status"
fi

if [[ "$offline" == false ]]; then
    cp "$spec" "$RECORDED_SPEC"
fi
rm -rf "$CLIENT_DIR"
cp -R "$work/client" "$CLIENT_DIR"
echo "==> Wrote $(ls "$CLIENT_DIR" | wc -l | tr -d ' ') files to ${CLIENT_DIR#"$REPO_DIR"/}"
