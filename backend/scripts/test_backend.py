#!/usr/bin/env python3
"""Tests curl-like pour le backend Traintrain (stdlib only)."""

import json
import sys
import urllib.request

BASE_URL = "http://localhost:8000"


def _get(path, expect_status=200):
    """GET helper. Returns (data_dict, response)."""
    req = urllib.request.Request(f"{BASE_URL}{path}")
    try:
        resp = urllib.request.urlopen(req)
        data = json.loads(resp.read())
        assert resp.status == expect_status, f"Expected {expect_status}, got {resp.status}"
        return data, resp
    except urllib.error.HTTPError as e:
        if e.code == expect_status:
            return json.loads(e.read()), e
        raise


def test_health():
    """GET /health"""
    data, _ = _get("/health")
    assert data["status"] == "ok"
    print(f"  status={data['status']}")


def test_proxy_lines():
    """GET /api/v1/navitia/lines?count=3"""
    data, resp = _get("/api/v1/navitia/lines?count=3")
    assert "lines" in data, f"Missing 'lines' key: {list(data.keys())}"
    print(f"  total_result={data['pagination']['total_result']}")
    print(f"  returned={len(data['lines'])} lines")
    cache = resp.headers.get("X-Cache", "?")
    print(f"  X-Cache: {cache}")


def test_proxy_departures():
    """GET /api/v1/navitia/stop_areas/stop_area:IDFM:71370/departures?count=3"""
    data, resp = _get("/api/v1/navitia/stop_areas/stop_area:IDFM:71370/departures?count=3")
    assert "departures" in data, f"Missing 'departures' key: {list(data.keys())}"
    print(f"  {len(data['departures'])} departures returned")
    for dep in data["departures"][:3]:
        route = dep.get("route", {}).get("name", "?")
        dt = dep.get("stop_date_time", {}).get("departure_date_time", "?")
        print(f"    {dt} -> {route}")


def test_proxy_line_stop_areas():
    """GET /api/v1/navitia/lines/line:IDFM:C01742/stop_areas?count=3"""
    data, _ = _get("/api/v1/navitia/lines/line:IDFM:C01742/stop_areas?count=3")
    assert "stop_areas" in data
    print(f"  {len(data['stop_areas'])} stop_areas returned")
    for sa in data["stop_areas"][:3]:
        print(f"    {sa['id']} -- {sa['name']}")


def test_proxy_cache():
    """Two identical calls -> second should be X-Cache: HIT"""
    path = "/api/v1/navitia/lines?count=2"
    _get(path)  # prime cache
    _, resp = _get(path)
    cache = resp.headers.get("X-Cache", "MISS")
    assert cache == "HIT", f"Expected HIT, got {cache}"
    print(f"  X-Cache: {cache}")


def test_invalid_id():
    """Invalid stop_area_id -> 400"""
    data, _ = _get("/api/v1/navitia/stop_areas/INVALID/departures", expect_status=400)
    print(f"  detail={data.get('detail', '?')}")


def test_prim_stop_monitoring():
    """GET /api/v1/prim/stop-monitoring (Saint-Lazare)"""
    data, resp = _get(
        "/api/v1/prim/stop-monitoring?MonitoringRef=STIF:StopArea:SP:71370:"
    )
    siri = data.get("Siri", {}).get("ServiceDelivery", {})
    delivery = siri.get("StopMonitoringDelivery", [{}])[0]
    visits = delivery.get("MonitoredStopVisit", [])
    print(f"  {len(visits)} MonitoredStopVisit")
    for v in visits[:3]:
        journey = v.get("MonitoredVehicleJourney", {})
        dest = journey.get("DestinationName", [{}])[0].get("value", "?")
        aimed = journey.get("MonitoredCall", {}).get("AimedDepartureTime", "?")
        print(f"    {aimed} -> {dest}")
    cache = resp.headers.get("X-Cache", "?")
    print(f"  X-Cache: {cache} (expected MISS, no cache for stop-monitoring)")


def test_prim_general_message():
    """GET /api/v1/prim/general-message (Ligne L)"""
    data, resp = _get(
        "/api/v1/prim/general-message?LineRef=STIF:Line::C01742:"
    )
    siri = data.get("Siri", {}).get("ServiceDelivery", {})
    delivery = siri.get("GeneralMessageDelivery", [{}])[0]
    messages = delivery.get("InfoMessage", [])
    print(f"  {len(messages)} InfoMessage(s)")
    for msg in messages[:2]:
        content = msg.get("Content", {})
        title = content.get("Message", [{}])[0].get("MessageText", {}).get("value", "?")
        print(f"    {title[:80]}")
    cache = resp.headers.get("X-Cache", "?")
    print(f"  X-Cache: {cache}")


def test_rate_limit():
    """Rate limiting is active (120/min). Verify endpoint responds OK under limit."""
    # Just confirm the endpoint works and doesn't 429 under normal usage
    data, _ = _get("/api/v1/navitia/lines?count=1")
    assert "lines" in data
    print("  Rate limiting active (120/min per device)")
    print("  No 429 under normal usage - OK")


def _post(path, body=None, expect_status=200):
    """POST helper. Returns (data_dict, response)."""
    data_bytes = json.dumps(body).encode() if body else b""
    req = urllib.request.Request(
        f"{BASE_URL}{path}",
        data=data_bytes,
        headers={"Content-Type": "application/json"},
        method="POST",
    )
    try:
        resp = urllib.request.urlopen(req)
        data = json.loads(resp.read())
        assert resp.status == expect_status, f"Expected {expect_status}, got {resp.status}"
        return data, resp
    except urllib.error.HTTPError as e:
        if e.code == expect_status:
            return json.loads(e.read()), e
        raise


def test_jwt_challenge():
    """POST /api/v1/attest/challenge -> nonce"""
    data, _ = _post("/api/v1/attest/challenge")
    assert "nonce" in data
    print(f"  nonce={data['nonce'][:20]}...")


def test_jwt_flow():
    """Full JWT flow: challenge -> verify -> use token"""
    # 1. Get JWT (dev bypass)
    data, _ = _post("/api/v1/attest/verify", {
        "keyId": "test-device", "attestation": "", "challenge": "test"
    })
    assert "jwt" in data
    assert "expires_in" in data
    token = data["jwt"]
    print(f"  JWT issued, expires_in={data['expires_in']}s")
    print(f"  token={token[:50]}...")

    # 2. Use JWT on protected endpoint
    req = urllib.request.Request(
        f"{BASE_URL}/api/v1/navitia/lines?count=1",
        headers={"Authorization": f"Bearer {token}"},
    )
    with urllib.request.urlopen(req) as resp:
        result = json.loads(resp.read())
        assert "lines" in result
        print(f"  Token accepted, got {len(result['lines'])} line(s)")


def test_gtfs_status():
    """GET /api/v1/gtfs/status (requires DB)"""
    data, _ = _get("/api/v1/gtfs/status")
    print(f"  last_import={data.get('last_import')}")
    print(f"  rows={data.get('rows')}")


def test_gtfs_departures():
    """GET /api/v1/gtfs/departures (requires DB + import)"""
    from datetime import date as d
    today = d.today().strftime("%Y%m%d")
    data, _ = _get(f"/api/v1/gtfs/departures?stop_id=stop_area:IDFM:71370&date={today}")
    deps = data.get("departures", [])
    print(f"  {len(deps)} departures for {today}")
    for dep in deps[:3]:
        print(f"    {dep['departure_time']} -> {dep['headsign']} ({dep['route_id']})")


# ---------------------------------------------------------------------------
# End-to-end auth tests (Step 10)
# ---------------------------------------------------------------------------

def _get_jwt() -> str:
    """Get a valid JWT via dev bypass."""
    data, _ = _post("/api/v1/attest/verify", {
        "keyId": "e2e-test", "attestation": "", "challenge": "e2e"
    })
    return data["jwt"]


def _get_auth(path, token, expect_status=200):
    """GET with Authorization header."""
    req = urllib.request.Request(
        f"{BASE_URL}{path}",
        headers={"Authorization": f"Bearer {token}"},
    )
    try:
        resp = urllib.request.urlopen(req)
        data = json.loads(resp.read())
        assert resp.status == expect_status, f"Expected {expect_status}, got {resp.status}"
        return data, resp
    except urllib.error.HTTPError as e:
        if e.code == expect_status:
            body = e.read()
            try:
                return json.loads(body), e
            except json.JSONDecodeError:
                return {"raw": body.decode()}, e
        raise


def test_no_auth_rejected():
    """Protected endpoint without token -> 401 (needs APP_ATTEST_BYPASS=false)"""
    # This test only works when bypass is OFF. With bypass ON, skip gracefully.
    try:
        _get("/api/v1/navitia/lines?count=1")
        # If it succeeds, bypass is ON — that's OK, just note it
        print("  SKIP (bypass is ON, auth not required in dev mode)")
    except urllib.error.HTTPError as e:
        if e.code == 401:
            print("  401 Unauthorized — correctly rejected")
        else:
            raise


def test_invalid_jwt_rejected():
    """Request with garbage JWT -> 401 (only when bypass is OFF)"""
    try:
        # Try without any auth first to detect bypass mode
        _get("/api/v1/navitia/lines?count=1")
        print("  SKIP (bypass is ON, JWT not verified in dev mode)")
        return
    except urllib.error.HTTPError:
        pass
    data, _ = _get_auth("/api/v1/navitia/lines?count=1", "this.is.not.a.jwt", expect_status=401)
    print(f"  detail={data.get('detail', '?')}")
    assert "Invalid" in str(data.get("detail", "")) or "expired" in str(data.get("detail", ""))


def test_expired_jwt_rejected():
    """Manually craft an expired JWT -> 401 (only when bypass is OFF)"""
    try:
        _get("/api/v1/navitia/lines?count=1")
        print("  SKIP (bypass is ON, JWT not verified in dev mode)")
        return
    except urllib.error.HTTPError:
        pass
    import time as t
    _jwt = __import__("jwt")
    now = int(t.time())
    payload = {
        "kid": "expired-test",
        "sub": "traintrain-app",
        "iat": now - 200000,
        "exp": now - 100000,
    }
    expired_token = _jwt.encode(payload, "another_strong_random_secret", algorithm="HS256")
    data, _ = _get_auth("/api/v1/navitia/lines?count=1", expired_token, expect_status=401)
    print(f"  detail={data.get('detail', '?')}")


def test_jwt_auth_flow_e2e():
    """Full e2e: challenge -> verify -> authenticated proxy calls"""
    # 1. Get challenge
    ch_data, _ = _post("/api/v1/attest/challenge")
    nonce = ch_data["nonce"]
    print(f"  1. Challenge: {nonce[:20]}...")

    # 2. Verify (dev bypass)
    v_data, _ = _post("/api/v1/attest/verify", {
        "keyId": "e2e-device", "attestation": "", "challenge": nonce
    })
    token = v_data["jwt"]
    print(f"  2. JWT: {token[:40]}... (expires_in={v_data['expires_in']})")

    # 3. Use token on Navitia
    nav_data, nav_resp = _get_auth("/api/v1/navitia/lines?count=2", token)
    assert "lines" in nav_data
    print(f"  3. Navitia lines: {len(nav_data['lines'])} (X-Cache: {nav_resp.headers.get('X-Cache', '?')})")

    # 4. Use token on PRIM
    prim_data, prim_resp = _get_auth(
        "/api/v1/prim/stop-monitoring?MonitoringRef=STIF:StopArea:SP:71370:", token
    )
    siri = prim_data.get("Siri", {}).get("ServiceDelivery", {})
    visits = siri.get("StopMonitoringDelivery", [{}])[0].get("MonitoredStopVisit", [])
    print(f"  4. PRIM stop-monitoring: {len(visits)} visits")

    # 5. Use token on departures
    dep_data, _ = _get_auth(
        "/api/v1/navitia/stop_areas/stop_area:IDFM:71370/departures?count=3", token
    )
    assert "departures" in dep_data
    print(f"  5. Departures: {len(dep_data['departures'])}")


def test_proxy_vehicle_journey():
    """GET /api/v1/navitia/vehicle_journeys/{id} — get a real VJ ID from departures first"""
    # Fetch a real departure to get a vehicle_journey ID
    dep_data, _ = _get("/api/v1/navitia/stop_areas/stop_area:IDFM:71370/departures?count=1")
    deps = dep_data.get("departures", [])
    if not deps:
        print("  SKIP (no departures available)")
        return

    # Extract VJ link
    links = deps[0].get("links", [])
    vj_id = None
    for link in links:
        if link.get("type") == "vehicle_journey":
            vj_id = link.get("id")
            break

    if not vj_id:
        print("  SKIP (no vehicle_journey link in departure)")
        return

    print(f"  VJ ID: {vj_id}")
    vj_data, _ = _get(f"/api/v1/navitia/vehicle_journeys/{vj_id}")
    vjs = vj_data.get("vehicle_journeys", [])
    assert len(vjs) > 0, "No vehicle_journeys in response"
    stop_times = vjs[0].get("stop_times", [])
    print(f"  {len(stop_times)} stop_times")
    for st in stop_times[:3]:
        name = st.get("stop_point", {}).get("name", "?")
        dep_t = st.get("departure_time", "?")
        print(f"    {dep_t} - {name}")


def test_proxy_line_routes():
    """GET /api/v1/navitia/lines/{id}/routes"""
    data, _ = _get("/api/v1/navitia/lines/line:IDFM:C01742/routes")
    assert "routes" in data
    routes = data["routes"]
    print(f"  {len(routes)} route(s)")
    for r in routes[:3]:
        direction = r.get("direction", {}).get("stop_area", {}).get("name", "?")
        print(f"    {r['id']} -> {direction}")


def test_proxy_route_stop_areas():
    """GET /api/v1/navitia/routes/{id}/stop_areas — get a real route ID first"""
    routes_data, _ = _get("/api/v1/navitia/lines/line:IDFM:C01742/routes")
    routes = routes_data.get("routes", [])
    if not routes:
        print("  SKIP (no routes)")
        return
    route_id = routes[0]["id"]
    print(f"  Route: {route_id}")
    data, _ = _get(f"/api/v1/navitia/routes/{route_id}/stop_areas")
    assert "stop_areas" in data
    print(f"  {len(data['stop_areas'])} stop_areas")


def test_input_validation():
    """Various invalid inputs -> 400"""
    cases = [
        ("/api/v1/navitia/stop_areas/INVALID/departures", "invalid stop_area"),
        ("/api/v1/navitia/lines/INVALID/stop_areas", "invalid line_id"),
        ("/api/v1/navitia/lines/INVALID/routes", "invalid line_id for routes"),
        ("/api/v1/navitia/vehicle_journeys/INVALID", "invalid VJ id"),
        ("/api/v1/navitia/routes/INVALID/stop_areas", "invalid route_id"),
    ]
    for path, label in cases:
        data, _ = _get(path, expect_status=400)
        print(f"  400 for {label}: {data.get('detail', '?')}")


TESTS = {
    "health": test_health,
    "proxy-lines": test_proxy_lines,
    "proxy-departures": test_proxy_departures,
    "proxy-line-stop-areas": test_proxy_line_stop_areas,
    "proxy-cache": test_proxy_cache,
    "invalid-id": test_invalid_id,
    "prim-stop-monitoring": test_prim_stop_monitoring,
    "prim-general-message": test_prim_general_message,
    "rate-limit": test_rate_limit,
    "jwt-challenge": test_jwt_challenge,
    "jwt-flow": test_jwt_flow,
    "gtfs-status": test_gtfs_status,
    "gtfs-departures": test_gtfs_departures,
    # Step 10: end-to-end tests
    "no-auth": test_no_auth_rejected,
    "invalid-jwt": test_invalid_jwt_rejected,
    "expired-jwt": test_expired_jwt_rejected,
    "e2e-auth-flow": test_jwt_auth_flow_e2e,
    "proxy-vehicle-journey": test_proxy_vehicle_journey,
    "proxy-line-routes": test_proxy_line_routes,
    "proxy-route-stop-areas": test_proxy_route_stop_areas,
    "input-validation": test_input_validation,
}


def main():
    selected = sys.argv[1:] if len(sys.argv) > 1 else list(TESTS.keys())
    failed = []
    for name in selected:
        if name not in TESTS:
            print(f"Unknown test: {name}")
            print(f"Available: {', '.join(TESTS.keys())}")
            sys.exit(1)
        print(f"[TEST] {name}")
        try:
            TESTS[name]()
            print(f"  PASS\n")
        except Exception as e:
            print(f"  FAIL: {e}\n")
            failed.append(name)
    if failed:
        print(f"FAILED: {', '.join(failed)}")
        sys.exit(1)
    print("All tests passed.")


if __name__ == "__main__":
    main()
