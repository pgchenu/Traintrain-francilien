#!/usr/bin/env bash
set -euo pipefail

# Smoke test for production deployment
# Usage: ./scripts/smoke_test.sh [BASE_URL]

BASE_URL="${1:-https://traintrain.chenu.ch}"
PASS=0
FAIL=0

GREEN='\033[0;32m'
RED='\033[0;31m'
NC='\033[0m'

check() {
    local name="$1"
    local url="$2"
    local expect="${3:-200}"

    code=$(curl -sf -o /dev/null -w "%{http_code}" "$url" 2>/dev/null || echo "000")
    if [ "$code" = "$expect" ]; then
        echo -e "  ${GREEN}PASS${NC} $name (HTTP $code)"
        PASS=$((PASS + 1))
    else
        echo -e "  ${RED}FAIL${NC} $name (expected $expect, got $code)"
        FAIL=$((FAIL + 1))
    fi
}

echo "Smoke testing $BASE_URL"
echo ""

# 1. Health (no auth)
check "health" "$BASE_URL/health"

# 2. Challenge endpoint (no auth)
CHALLENGE=$(curl -sf -X POST "$BASE_URL/api/v1/attest/challenge" 2>/dev/null || echo "")
if echo "$CHALLENGE" | python3 -c "import sys,json; d=json.load(sys.stdin); assert 'nonce' in d" 2>/dev/null; then
    echo -e "  ${GREEN}PASS${NC} challenge (nonce received)"
    PASS=$((PASS + 1))
else
    echo -e "  ${RED}FAIL${NC} challenge (no nonce)"
    FAIL=$((FAIL + 1))
fi

# 3. Unauthenticated request should be rejected in production
code=$(curl -sf -o /dev/null -w "%{http_code}" "$BASE_URL/api/v1/navitia/lines?count=1" 2>/dev/null || echo "000")
if [ "$code" = "401" ]; then
    echo -e "  ${GREEN}PASS${NC} auth required (HTTP 401)"
    PASS=$((PASS + 1))
else
    echo -e "  ${RED}FAIL${NC} auth check (expected 401, got $code)"
    FAIL=$((FAIL + 1))
fi

# 4. HTTPS redirect
if [ "${BASE_URL:0:5}" = "https" ]; then
    HTTP_URL="http${BASE_URL:5}"
    redir_code=$(curl -sf -o /dev/null -w "%{http_code}" -L "$HTTP_URL/health" 2>/dev/null || echo "000")
    if [ "$redir_code" = "200" ]; then
        echo -e "  ${GREEN}PASS${NC} HTTP->HTTPS redirect"
        PASS=$((PASS + 1))
    else
        echo -e "  ${RED}FAIL${NC} HTTP->HTTPS redirect (got $redir_code)"
        FAIL=$((FAIL + 1))
    fi
fi

# 5. Swagger disabled in production
check "swagger-disabled" "$BASE_URL/docs" "404"

echo ""
echo "Results: $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ] && exit 0 || exit 1
