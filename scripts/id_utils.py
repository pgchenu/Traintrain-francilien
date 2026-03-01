"""
Utilitaires de conversion d'identifiants entre les formats GTFS, Navitia et SIRI
utilisés par l'Île-de-France Mobilités.

Formats d'IDs :
  GTFS stop   : "monomodalStopPlace:43047" | "StopPoint:IDFM:SP:474145"
  Navitia stop: "stop_area:IDFM:43047"
  SIRI stop   : "STIF:StopPoint:Q:43047:"

  GTFS line   : "IDFM:C01742"
  Navitia line: "line:IDFM:C01742"
  SIRI line   : "IDFM:C01742"
"""


def gtfs_stop_to_navitia(gtfs_id: str) -> str:
    """
    Convertit un ID d'arrêt GTFS vers le format Navitia stop_area.

    Exemples :
      'monomodalStopPlace:43047'  -> 'stop_area:IDFM:43047'
      'StopPoint:IDFM:SP:474145'  -> 'stop_area:IDFM:474145'
      'stop_area:IDFM:43047'      -> 'stop_area:IDFM:43047'  (déjà bon)
    """
    if gtfs_id.startswith("stop_area:"):
        return gtfs_id

    if gtfs_id.startswith("monomodalStopPlace:"):
        numeric_id = gtfs_id.split(":", 1)[1]
        return f"stop_area:IDFM:{numeric_id}"

    if gtfs_id.startswith("StopPoint:IDFM:SP:"):
        numeric_id = gtfs_id.split("SP:", 1)[1]
        return f"stop_area:IDFM:{numeric_id}"

    # Fallback : tenter d'extraire la partie numérique finale
    parts = gtfs_id.rsplit(":", 1)
    if len(parts) == 2 and parts[1].isdigit():
        return f"stop_area:IDFM:{parts[1]}"

    return gtfs_id  # Retourner tel quel si format inconnu


def gtfs_line_to_navitia(gtfs_id: str) -> str:
    """
    Convertit un ID de ligne GTFS vers le format Navitia.

    Exemples :
      'IDFM:C01742'       -> 'line:IDFM:C01742'
      'line:IDFM:C01742'  -> 'line:IDFM:C01742'  (déjà bon)
    """
    if gtfs_id.startswith("line:"):
        return gtfs_id
    return f"line:{gtfs_id}"


def navitia_line_to_siri(navitia_id: str) -> str:
    """
    Convertit un ID de ligne Navitia vers le format SIRI LineRef court (IDFM:Cxxxxx).
    Utilisé comme identifiant interne dans l'app.

    Exemples :
      'line:IDFM:C01742' -> 'IDFM:C01742'
    """
    if navitia_id.startswith("line:"):
        return navitia_id[len("line:"):]
    return navitia_id


def navitia_line_to_siri_strict(navitia_id: str) -> str:
    """
    Convertit un ID de ligne Navitia vers le format SIRI LineRef strict attendu par l'API PRIM.
    Format cible : 'STIF:Line::{code}:' (ex: 'STIF:Line::C01742:')

    Exemples :
      'line:IDFM:C01742' -> 'STIF:Line::C01742:'
      'IDFM:C01742'      -> 'STIF:Line::C01742:'
    """
    # Extraire le code depuis 'line:IDFM:C01742' ou 'IDFM:C01742'
    idfm_id = navitia_line_to_siri(navitia_id)  # -> 'IDFM:C01742'
    if idfm_id.startswith("IDFM:"):
        code = idfm_id[len("IDFM:"):]
        return f"STIF:Line::{code}:"
    return idfm_id


def navitia_stop_to_siri(navitia_id: str) -> str:
    """
    Convertit un stop_area Navitia vers le format SIRI MonitoringRef.

    Exemples :
      'stop_area:IDFM:43047' -> 'STIF:StopPoint:Q:43047:'
    """
    if navitia_id.startswith("stop_area:IDFM:"):
        numeric_id = navitia_id[len("stop_area:IDFM:"):]
        return f"STIF:StopPoint:Q:{numeric_id}:"
    return navitia_id


if __name__ == "__main__":
    print("=== Conversions GTFS → Navitia (arrêts) ===")
    examples_stop = [
        "monomodalStopPlace:43047",
        "StopPoint:IDFM:SP:474145",
        "stop_area:IDFM:71370",
    ]
    for s in examples_stop:
        print(f"  {s!r:45s} -> {gtfs_stop_to_navitia(s)!r}")

    print()
    print("=== Conversions GTFS → Navitia (lignes) ===")
    examples_line = [
        "IDFM:C01742",
        "line:IDFM:C01383",
    ]
    for l in examples_line:
        print(f"  {l!r:35s} -> {gtfs_line_to_navitia(l)!r}")

    print()
    print("=== Navitia → SIRI ===")
    print(f"  {'line:IDFM:C01742'!r:35s} -> {navitia_line_to_siri('line:IDFM:C01742')!r}  (court)")
    print(f"  {'line:IDFM:C01742'!r:35s} -> {navitia_line_to_siri_strict('line:IDFM:C01742')!r}  (strict PRIM)")
    print(f"  {'stop_area:IDFM:43047'!r:35s} -> {navitia_stop_to_siri('stop_area:IDFM:43047')!r}")
