import httpx
from cachetools import TTLCache


class UpstreamProxy:
    def __init__(self, prim_api_key: str):
        self.client = httpx.AsyncClient(timeout=20.0)
        self.prim_api_key = prim_api_key
        self.navitia_base = "https://prim.iledefrance-mobilites.fr/marketplace/v2/navitia"
        self.prim_base = "https://prim.iledefrance-mobilites.fr/marketplace"

        # TTL caches
        self.cache_catalog = TTLCache(maxsize=200, ttl=21600)     # 6h
        self.cache_departures = TTLCache(maxsize=500, ttl=300)    # 5 min
        self.cache_vehicle = TTLCache(maxsize=200, ttl=3600)      # 1h
        self.cache_disruptions = TTLCache(maxsize=100, ttl=30)    # 30s

    def _cache_for(self, path: str) -> TTLCache | None:
        if "departures" in path:
            return self.cache_departures
        if "vehicle_journeys" in path:
            return self.cache_vehicle
        if any(k in path for k in ("lines", "stop_areas", "routes")):
            return self.cache_catalog
        return None

    def _cache_key(self, path: str, params: dict) -> str:
        sorted_params = "&".join(f"{k}={v}" for k, v in sorted(params.items()))
        return f"{path}?{sorted_params}"

    async def proxy_navitia(self, path: str, params: dict) -> tuple[bytes, int, bool]:
        """Returns (content, status_code, cache_hit)."""
        cache = self._cache_for(path)
        key = self._cache_key(path, params)

        if cache is not None and key in cache:
            return cache[key], 200, True

        url = f"{self.navitia_base}/{path}"
        headers = {"apikey": self.prim_api_key, "Accept": "application/json"}

        try:
            resp = await self.client.get(url, params=params, headers=headers)
        except httpx.TimeoutException:
            return b'{"error": "upstream timeout"}', 504, False
        except httpx.HTTPError:
            return b'{"error": "upstream error"}', 502, False

        if resp.status_code == 200 and cache is not None:
            cache[key] = resp.content

        status = self._translate_status(resp.status_code)
        return resp.content, status, False

    async def proxy_prim(self, path: str, params: dict) -> tuple[bytes, int, bool]:
        """Returns (content, status_code, cache_hit). No cache for stop-monitoring."""
        cache = self.cache_disruptions if "general-message" in path else None
        key = self._cache_key(path, params)

        if cache is not None and key in cache:
            return cache[key], 200, True

        url = f"{self.prim_base}/{path}"
        headers = {"apikey": self.prim_api_key}

        try:
            resp = await self.client.get(url, params=params, headers=headers)
        except httpx.TimeoutException:
            return b'{"error": "upstream timeout"}', 504, False
        except httpx.HTTPError:
            return b'{"error": "upstream error"}', 502, False

        if resp.status_code == 200 and cache is not None:
            cache[key] = resp.content

        status = self._translate_status(resp.status_code)
        return resp.content, status, False

    @staticmethod
    def _translate_status(upstream_status: int) -> int:
        if upstream_status == 200:
            return 200
        if upstream_status == 429:
            return 429
        if upstream_status >= 500:
            return 502
        if upstream_status == 401:
            return 502
        return upstream_status

    async def close(self):
        await self.client.aclose()
