from __future__ import annotations

import urllib.error
import urllib.request


class HealthClient:
    def __init__(self, timeout_s: float = 2.0) -> None:
        self.timeout_s = timeout_s

    def is_healthy(self, url: str) -> bool:
        try:
            with urllib.request.urlopen(url, timeout=self.timeout_s) as resp:
                if resp.status != 200:
                    return False
                body = resp.read(64)
                return b"ok" in body.lower()
        except (urllib.error.URLError, TimeoutError, OSError):
            return False
