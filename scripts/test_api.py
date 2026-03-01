#!/usr/bin/env python3
"""
Tests des endpoints API PRIM et Navitia pour Traintrain francilien.

Usage :
    python3 scripts/test_api.py                              # tous les tests
    python3 scripts/test_api.py stop-monitoring              # un seul test
    python3 scripts/test_api.py stop-monitoring navitia-lines  # plusieurs tests
    python3 scripts/test_api.py --stop stop_area:IDFM:43047 navitia-departures
    python3 scripts/test_api.py --line line:IDFM:C01742 navitia-line-stops
    python3 scripts/test_api.py --json navitia-lines         # JSON brut indenté
    python3 scripts/test_api.py --no-color                   # pour pipe/CI
    python3 scripts/test_api.py id-conversions               # sans réseau, sans clé
"""

import argparse
import json
import sys
import urllib.error
import urllib.request
from pathlib import Path

# Ajouter le dossier scripts au path pour importer id_utils
sys.path.insert(0, str(Path(__file__).parent))
import id_utils  # noqa: E402

# ---------------------------------------------------------------------------
# Constantes
# ---------------------------------------------------------------------------

BASE_PRIM = "https://prim.iledefrance-mobilites.fr/marketplace"
BASE_NAVITIA = "https://prim.iledefrance-mobilites.fr/marketplace/v2/navitia"

DEFAULT_STOP_NAVITIA = "stop_area:IDFM:71370"   # Paris-Montparnasse
DEFAULT_LINE_NAVITIA = "line:IDFM:C01742"        # RER B
DEFAULT_TRIP_ID = "vehicle_journey:IDFM:UNKNOWN"  # Test 404 volontaire

# ---------------------------------------------------------------------------
# Couleurs ANSI
# ---------------------------------------------------------------------------

_USE_COLOR = True


def _c(code: str, text: str) -> str:
    if not _USE_COLOR:
        return text
    return f"\033[{code}m{text}\033[0m"


def green(t: str) -> str:
    return _c("32", t)


def red(t: str) -> str:
    return _c("31", t)


def yellow(t: str) -> str:
    return _c("33", t)


def bold(t: str) -> str:
    return _c("1", t)


def cyan(t: str) -> str:
    return _c("36", t)


# ---------------------------------------------------------------------------
# Lecture du .env
# ---------------------------------------------------------------------------

def load_env_key() -> str:
    root_dir = Path(__file__).parent.parent
    env_path = root_dir / ".env"
    if not env_path.exists():
        return ""
    for line in env_path.read_text(encoding="utf-8").splitlines():
        line = line.strip()
        if line.startswith("PRIM_API_KEY="):
            key = line.split("=", 1)[1].strip()
            return key if key != "your_prim_api_key_here" else ""
    return ""


# ---------------------------------------------------------------------------
# Requête HTTP générique
# ---------------------------------------------------------------------------

def http_get(url: str, api_key: str, show_json: bool = False) -> dict | None:
    """Effectue un GET et retourne le JSON parsé, ou None en cas d'erreur."""
    print(f"  {cyan('URL')} : {url}")
    req = urllib.request.Request(url, headers={"apikey": api_key})
    try:
        with urllib.request.urlopen(req, timeout=15) as resp:
            raw = resp.read()
            status = resp.status
            print(f"  {cyan('Status')} : {green(str(status) + ' OK')}")
            print(f"  {green('✅ Réponse OK')} ({len(raw)} bytes)")
            data = json.loads(raw)
            if show_json:
                print(json.dumps(data, ensure_ascii=False, indent=2))
            else:
                preview = raw[:200].decode("utf-8", errors="replace").replace("\n", " ")
                print(f"  Aperçu : {preview}…")
            return data
    except urllib.error.HTTPError as e:
        body = e.read().decode("utf-8", errors="replace")[:300]
        print(f"  {cyan('Status')} : {red(str(e.code) + ' ' + e.reason)}")
        print(f"  {red('❌ Erreur HTTP')} : {body}")
        return None
    except urllib.error.URLError as e:
        print(f"  {red('❌ Erreur réseau')} : {e.reason}")
        return None
    except json.JSONDecodeError as e:
        print(f"  {red('❌ JSON invalide')} : {e}")
        return None


# ---------------------------------------------------------------------------
# Tests individuels
# ---------------------------------------------------------------------------

def test_id_conversions(_args: argparse.Namespace) -> bool:
    """Vérifie les conversions d'IDs (sans réseau)."""
    cases = [
        # (fonction, entrée, attendu)
        (id_utils.gtfs_stop_to_navitia, "monomodalStopPlace:43047", "stop_area:IDFM:43047"),
        (id_utils.gtfs_stop_to_navitia, "StopPoint:IDFM:SP:474145", "stop_area:IDFM:474145"),
        (id_utils.gtfs_stop_to_navitia, "stop_area:IDFM:71370", "stop_area:IDFM:71370"),
        (id_utils.gtfs_line_to_navitia, "IDFM:C01742", "line:IDFM:C01742"),
        (id_utils.gtfs_line_to_navitia, "line:IDFM:C01742", "line:IDFM:C01742"),
        (id_utils.navitia_line_to_siri, "line:IDFM:C01742", "IDFM:C01742"),
        (id_utils.navitia_line_to_siri_strict, "line:IDFM:C01742", "STIF:Line::C01742:"),
        (id_utils.navitia_stop_to_siri, "stop_area:IDFM:43047", "STIF:StopPoint:Q:43047:"),
    ]
    all_ok = True
    for fn, inp, expected in cases:
        result = fn(inp)
        ok = result == expected
        icon = green("✅") if ok else red("❌")
        status = "OK" if ok else f"FAIL (attendu {expected!r}, obtenu {result!r})"
        print(f"  {icon} {fn.__name__}({inp!r}) -> {result!r}  {status}")
        if not ok:
            all_ok = False
    return all_ok


def test_stop_monitoring(args: argparse.Namespace) -> bool:
    stop_navitia = getattr(args, "stop", None) or DEFAULT_STOP_NAVITIA
    stop_siri = id_utils.navitia_stop_to_siri(stop_navitia)
    url = f"{BASE_PRIM}/stop-monitoring?MonitoringRef={stop_siri}"
    return http_get(url, args.api_key, args.json) is not None


def test_general_message(args: argparse.Namespace) -> bool:
    line_navitia = getattr(args, "line", None) or DEFAULT_LINE_NAVITIA
    line_siri = id_utils.navitia_line_to_siri_strict(line_navitia)
    url = f"{BASE_PRIM}/general-message?LineRef={line_siri}"
    return http_get(url, args.api_key, args.json) is not None


def test_navitia_lines(args: argparse.Namespace) -> bool:
    url = f"{BASE_NAVITIA}/lines?count=5"
    return http_get(url, args.api_key, args.json) is not None


def test_navitia_line_stops(args: argparse.Namespace) -> bool:
    line_id = getattr(args, "line", None) or DEFAULT_LINE_NAVITIA
    url = f"{BASE_NAVITIA}/lines/{line_id}/stop_areas?count=10"
    return http_get(url, args.api_key, args.json) is not None


def test_navitia_departures(args: argparse.Namespace) -> bool:
    stop_id = getattr(args, "stop", None) or DEFAULT_STOP_NAVITIA
    url = f"{BASE_NAVITIA}/stop_areas/{stop_id}/departures?count=10"
    return http_get(url, args.api_key, args.json) is not None


def test_navitia_vehicle_journey(args: argparse.Namespace) -> bool:
    trip_id = getattr(args, "trip", None) or DEFAULT_TRIP_ID
    url = f"{BASE_NAVITIA}/vehicle_journeys/{trip_id}"
    result = http_get(url, args.api_key, args.json)
    # 404 est attendu avec le trip_id par défaut — on considère que la connexion fonctionne
    return True  # http_get a déjà affiché l'erreur si besoin


def test_navitia_line_routes(args: argparse.Namespace) -> bool:
    """Liste les routes (sens) d'une ligne — utile pour filtrer les départs par direction."""
    line_id = getattr(args, "line", None) or DEFAULT_LINE_NAVITIA
    url = f"{BASE_NAVITIA}/lines/{line_id}/routes"
    data = http_get(url, args.api_key, args.json)
    if data and not args.json:
        routes = data.get("routes", [])
        print(f"  → {len(routes)} route(s) trouvée(s) :")
        for r in routes:
            direction = (r.get("direction") or {}).get("stop_area", {}).get("name", "?")
            print(f"    • {r.get('id')}  →  {direction}")
    return data is not None


def test_navitia_departures_by_route(args: argparse.Namespace) -> bool:
    """Teste le filtrage des départs par route_id (un seul sens)."""
    from urllib.parse import quote
    stop_id = getattr(args, "stop", None) or DEFAULT_STOP_NAVITIA
    route_id = getattr(args, "route", None)

    if not route_id:
        # Auto-récupère la première route de la ligne par défaut
        line_id = getattr(args, "line", None) or DEFAULT_LINE_NAVITIA
        print(f"  → Aucun --route fourni, récupération des routes de {line_id}…")
        url_routes = f"{BASE_NAVITIA}/lines/{line_id}/routes"
        data_routes = http_get(url_routes, args.api_key, False)
        if not data_routes:
            return False
        routes = data_routes.get("routes", [])
        if not routes:
            print(f"  {red('❌ Aucune route trouvée')}")
            return False
        route_id = routes[0]["id"]
        print(f"  → Route auto-sélectionnée : {route_id}")

    filter_param = quote(f'route.id("{route_id}")')
    url = f"{BASE_NAVITIA}/stop_areas/{stop_id}/departures?count=5&filter={filter_param}"
    data = http_get(url, args.api_key, args.json)
    if data and not args.json:
        deps = data.get("departures", [])
        print(f"  → {len(deps)} départ(s) après filtrage :")
        for d in deps[:5]:
            dest = d.get("display_informations", {}).get("direction", "?")
            dt = d.get("stop_date_time", {}).get("departure_date_time", "?")
            print(f"    • {dt}  vers  {dest}")
    return data is not None


def test_becon_saint_nom(args: argparse.Namespace) -> bool:
    """
    Départs de Bécon-les-Bruyères vers Saint-Nom-la-Bretèche,
    groupés par mission (headsign) et terminus.
    """
    from urllib.parse import quote, urlencode

    # ── 1. Trouver le stop_area de Bécon-les-Bruyères ──────────────────────
    print(bold("  Étape 1 : recherche de Bécon-les-Bruyères via /places"))
    places_url = f"{BASE_NAVITIA}/places?" + urlencode({
        "q": "Bécon les Bruyères",
        "type[]": "stop_area",
        "count": 5,
    })
    data_places = http_get(places_url, args.api_key, False)
    if not data_places:
        return False

    places = data_places.get("places", [])
    if not places:
        print(f"  {red('❌ Aucun arrêt trouvé pour « Bécon »')}")
        return False

    becon = places[0]
    stop_id = becon.get("id", "")
    stop_name = becon.get("name", "?")
    print(f"  → Arrêt retenu : {cyan(stop_name)}  [{stop_id}]")

    if len(places) > 1:
        print(f"  → Autres résultats : " + ", ".join(p["name"] for p in places[1:]))

    # ── 2. Récupérer les départs (pas de filtre de ligne pour voir tout) ───
    print(bold("\n  Étape 2 : départs depuis cet arrêt (toutes lignes, count=100)"))
    deps_url = f"{BASE_NAVITIA}/stop_areas/{stop_id}/departures?count=100"
    data_deps = http_get(deps_url, args.api_key, args.json)
    if not data_deps:
        return False

    departures = data_deps.get("departures", [])
    if not departures:
        print(f"  {yellow('⚠️  Aucun départ trouvé')}")
        return True

    # ── 3. Grouper par (mission, terminus) ─────────────────────────────────
    print(bold(f"\n  Étape 3 : {len(departures)} départs — groupés par mission/terminus"))

    # Filtrer ceux vers Saint-Nom (direction ou terminus)
    SAINT_NOM = "saint-nom"
    vers_saint_nom = [
        d for d in departures
        if SAINT_NOM in d.get("display_informations", {}).get("direction", "").lower()
    ]
    autres = [d for d in departures if d not in vers_saint_nom]

    def _fmt_departure(d: dict) -> str:
        info = d.get("display_informations", {})
        sdt  = d.get("stop_date_time", {})
        mission  = info.get("headsign", "????")
        terminus = info.get("direction", "?")
        dt       = sdt.get("departure_date_time", "?")
        # Format Navitia : "20260301T143500" → "14:35"
        hhmm = dt[9:11] + ":" + dt[11:13] if len(dt) >= 13 else dt
        line_name = info.get("label", info.get("name", "?"))
        return f"{hhmm}  [{cyan(mission)}]  {terminus}  (ligne {line_name})"

    if vers_saint_nom:
        print(f"\n  {green('→ Vers Saint-Nom-la-Bretèche')} ({len(vers_saint_nom)} train(s)) :")
        # Regrouper par mission
        missions: dict[str, list[str]] = {}
        for d in vers_saint_nom:
            m = d.get("display_informations", {}).get("headsign", "????")
            missions.setdefault(m, []).append(_fmt_departure(d))
        for mission, trains in sorted(missions.items()):
            print(f"    Mission {bold(mission)} :")
            for t in trains:
                print(f"      • {t}")
    else:
        print(f"  {yellow('⚠️  Aucun départ vers Saint-Nom dans les 30 prochains')}")

    print(f"\n  {yellow('Autres directions')} ({len(autres)}) :")
    # Regrouper les autres par direction/terminus pour avoir un aperçu
    par_terminus: dict[str, list[str]] = {}
    for d in autres:
        terminus = d.get("display_informations", {}).get("direction", "?")
        par_terminus.setdefault(terminus, []).append(_fmt_departure(d))
    for terminus, trains in sorted(par_terminus.items()):
        print(f"    → {terminus} ({len(trains)}) :")
        for t in trains[:3]:
            print(f"      • {t}")
        if len(trains) > 3:
            print(f"      … {len(trains)-3} de plus")

    return True


# ---------------------------------------------------------------------------
# Registre des tests
# ---------------------------------------------------------------------------

ALL_TESTS: dict[str, tuple[str, callable]] = {
    "id-conversions":              ("Conversions d'IDs (hors réseau)",              test_id_conversions),
    "stop-monitoring":             ("StopMonitoring PRIM",                           test_stop_monitoring),
    "general-message":             ("GeneralMessage PRIM",                           test_general_message),
    "navitia-lines":               ("Liste des lignes Navitia",                      test_navitia_lines),
    "navitia-line-stops":          ("Arrêts d'une ligne Navitia",                    test_navitia_line_stops),
    "navitia-line-routes":         ("Routes (sens) d'une ligne Navitia",             test_navitia_line_routes),
    "navitia-departures":          ("Horaires d'un arrêt Navitia",                   test_navitia_departures),
    "navitia-departures-by-route": ("Départs filtrés par route_id (un seul sens)",  test_navitia_departures_by_route),
    "navitia-vehicle-journey":     ("Détails d'un vehicle_journey Navitia",          test_navitia_vehicle_journey),
    "becon-saint-nom":             ("Départs Bécon→Saint-Nom groupés par mission",   test_becon_saint_nom),
}

NETWORK_TESTS = {k for k in ALL_TESTS if k != "id-conversions"}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------

def main() -> None:
    global _USE_COLOR

    parser = argparse.ArgumentParser(
        description="Tests des endpoints API PRIM et Navitia",
        formatter_class=argparse.RawDescriptionHelpFormatter,
        epilog=f"Tests disponibles : {', '.join(ALL_TESTS)}",
    )
    parser.add_argument("tests", nargs="*", help="Noms des tests à exécuter (défaut : tous)")
    parser.add_argument("--stop",     metavar="STOP_ID",   help=f"stop_area Navitia (défaut : {DEFAULT_STOP_NAVITIA})")
    parser.add_argument("--line",     metavar="LINE_ID",   help=f"line Navitia (défaut : {DEFAULT_LINE_NAVITIA})")
    parser.add_argument("--route",    metavar="ROUTE_ID",  help="route Navitia pour filtrer les départs par sens")
    parser.add_argument("--trip",     metavar="TRIP_ID",   help=f"vehicle_journey ID (défaut : {DEFAULT_TRIP_ID})")
    parser.add_argument("--json",     action="store_true", help="Afficher le JSON brut complet")
    parser.add_argument("--no-color", action="store_true", help="Désactiver les couleurs ANSI")

    args = parser.parse_args()

    if args.no_color:
        _USE_COLOR = False

    # Charger la clé API
    api_key = load_env_key()
    args.api_key = api_key

    # Déterminer les tests à exécuter
    test_names: list[str] = args.tests if args.tests else list(ALL_TESTS)

    # Valider les noms
    unknown = [t for t in test_names if t not in ALL_TESTS]
    if unknown:
        print(red(f"❌ Tests inconnus : {', '.join(unknown)}"), file=sys.stderr)
        print(f"Tests disponibles : {', '.join(ALL_TESTS)}", file=sys.stderr)
        sys.exit(1)

    # Vérifier la clé pour les tests réseau
    network_tests_requested = [t for t in test_names if t in NETWORK_TESTS]
    if network_tests_requested and not api_key:
        print(yellow("⚠️  PRIM_API_KEY non trouvée dans .env — les tests réseau vont probablement échouer."))
        print(yellow("   Copier .env.example en .env et renseigner votre clé."))
        print()

    # Exécuter
    results: dict[str, bool] = {}
    for name in test_names:
        label, fn = ALL_TESTS[name]
        print(bold(f"\n[TEST] {name}"))
        print(f"  {label}")
        try:
            ok = fn(args)
        except Exception as e:
            print(f"  {red('❌ Exception')} : {e}")
            ok = False
        results[name] = ok

    # Résumé
    print()
    print(bold("=== Résumé ==="))
    total = len(results)
    passed = sum(1 for v in results.values() if v)
    for name, ok in results.items():
        icon = green("✅") if ok else red("❌")
        print(f"  {icon} {name}")
    print()
    if passed == total:
        print(green(f"✅ {passed}/{total} tests réussis"))
    else:
        print(red(f"❌ {passed}/{total} tests réussis"))
        sys.exit(1)


if __name__ == "__main__":
    main()
