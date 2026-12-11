"""Optional native MLX burst adapter for a source installation of oMLX."""
import functools
import time
from gpucoord import Client


def install(engine_class=None, synchronize=None):
    if engine_class is None:
        from omlx.engine_core import EngineCore
        engine_class = EngineCore
    if synchronize is None:
        import mlx.core as mx
        synchronize = mx.synchronize
    original = engine_class._step_burst
    if getattr(original, "_gpu_coord", False):
        return

    @functools.wraps(original)
    def burst(self, *args, **kwargs):
        client = getattr(self, "_gpu_coord_client", None)
        if client is None:
            client = self._gpu_coord_client = Client("omlx")
        if client.handle is None:
            client.__enter__()
        keep = False
        try:
            start = time.monotonic()
            outputs = original(self, *args, **kwargs)
            keep = bool(self.scheduler.has_requests())
            if keep and outputs and outputs[-1].has_work and (client.budget() or 100) < 100:
                synchronize()
                elapsed = time.monotonic() - start
                # Bound additional cancellation latency on the single MLX worker.
                deadline = time.monotonic() + 0.1
                client.rest(elapsed, cancel=lambda: time.monotonic() >= deadline)
            return outputs
        except BaseException:
            keep = False
            raise
        finally:
            if not keep:
                client.close()
    burst._gpu_coord = True
    engine_class._step_burst = burst
    original_loop = engine_class._engine_loop

    @functools.wraps(original_loop)
    async def loop(self, *args, **kwargs):
        try:
            return await original_loop(self, *args, **kwargs)
        finally:
            client = getattr(self, "_gpu_coord_client", None)
            if client:
                client.close()
    engine_class._engine_loop = loop
