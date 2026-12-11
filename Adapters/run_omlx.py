"""Entrypoint used only by the oMLX server. Preserve normal CLI startup."""
import sys

if __name__ == "__main__":
    from omlx.cli import main
    try:
        from gpucoord import Client
        from omlx_adapter import install
        install()
        ready = Client("omlx", role="ready").__enter__()
        print("[GPU Coordinator] oMLX adapter ready", file=sys.stderr, flush=True)
    except Exception as e:
        print("[GPU Coordinator] No compatible adapter:", type(e).__name__, file=sys.stderr)
    main()
