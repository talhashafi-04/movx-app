import threading
import time
from collections import defaultdict, deque


class SlidingWindow:
    """Small in-process rate limiter (one API process; put a shared store in front if you scale out)."""

    def __init__(self):
        self._hits: dict[str, deque] = defaultdict(deque)
        self._lock = threading.Lock()

    def allow(self, key: str, limit: int, seconds: float = 60) -> bool:
        now = time.monotonic()
        with self._lock:
            q = self._hits[key]
            while q and now - q[0] > seconds:
                q.popleft()
            if len(q) >= limit:
                return False
            q.append(now)
            return True

    def clear(self):
        with self._lock:
            self._hits.clear()


login_limiter = SlidingWindow()
