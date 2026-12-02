#!/usr/bin/env bash
#
# Generates the Swift client for the fixture the way an app would: Scramble
# describes the running Laravel application, and `php artisan mobile:generate`
# writes the client from that description.
#
#   TestApp/scripts/generate-client.sh           # rewrite the client and the recorded document
#   TestApp/scripts/generate-client.sh --check   # fail if the checked-in client is out of date
#
# Builds on a fixture made by build-app.sh; APP_DIR selects another one. The
# options below must match LaravelPackage/tests/TestAppOptions.php.

set -euo pipefail

TESTAPP_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
REPO_DIR="$(cd "$TESTAPP_DIR/.." && pwd)"
APP_DIR="${APP_DIR:-$TESTAPP_DIR/.laravel}"
CLIENT_DIR="$REPO_DIR/Tests/LaravelMobileKitGeneratedClientTests/Generated"
RECORDED_SPEC="$REPO_DIR/LaravelPackage/tests/fixtures/testapp-openapi.json"

if [[ ! -f "$APP_DIR/artisan" ]]; then
    echo "error: no fixture in $APP_DIR; run TestApp/scripts/build-app.sh first" >&2
    exit 1
fi

if [[ ! -d "$APP_DIR/vendor/laravel-mobile-kit/laravel" ]]; then
    echo "==> Installing Scramble and the generator into the fixture"
    composer config repositories.mobile-kit \
        "{\"type\": \"path\", \"url\": \"$REPO_DIR/LaravelPackage\", \"options\": {\"symlink\": true}}" \
        --working-dir="$APP_DIR"
    composer require --dev --no-interaction --quiet --working-dir="$APP_DIR" \
        'dedoc/scramble:^0.13' 'laravel-mobile-kit/laravel:@dev'
fi

options=(
    --swift="$CLIENT_DIR"
    --exclude-path='/api/v1/*'
    --exclude-path='/api/uploads/storage/*'
    --exclude-tag=Diagnostics
)

if [[ "${1:-}" == "--check" ]]; then
    php "$APP_DIR/artisan" mobile:generate "${options[@]}" --check
else
    php "$APP_DIR/artisan" scramble:export --path="$RECORDED_SPEC" >/dev/null
    php "$APP_DIR/artisan" mobile:generate "${options[@]}"
fi
