import { useEffect, useState } from "react";

type WakeStatus = "idle" | "active" | "paused" | "unavailable";

export function useLiveWakeLock(enabled: boolean): WakeStatus {
  const [status, setStatus] = useState<WakeStatus>("idle");

  useEffect(() => {
    if (!enabled) {
      setStatus("idle");
      return;
    }
    if (!navigator.wakeLock?.request) {
      setStatus("unavailable");
      return;
    }

    let disposed = false;
    let pending = false;
    let retryRequested = false;
    let suspended = false;
    let sentinel: WakeLockSentinel | null = null;

    const release = async () => {
      const current = sentinel;
      sentinel = null;
      if (current && !current.released) {
        try {
          await current.release();
        } catch {
          // The browser may already have released it.
        }
      }
    };

    const acquire = async () => {
      if (
        disposed ||
        suspended ||
        sentinel ||
        document.visibilityState !== "visible"
      )
        return;
      if (pending) {
        retryRequested = true;
        return;
      }
      pending = true;
      retryRequested = false;
      try {
        const next = await navigator.wakeLock.request("screen");
        if (disposed || suspended || document.visibilityState !== "visible") {
          await next.release();
          return;
        }
        if (next.released) {
          setStatus("paused");
          return;
        }
        sentinel = next;
        setStatus("active");
        next.addEventListener("release", () => {
          if (sentinel !== next) return;
          sentinel = null;
          if (!disposed) setStatus("paused");
        });
      } catch {
        if (!disposed) setStatus("unavailable");
      } finally {
        pending = false;
        if (retryRequested) {
          retryRequested = false;
          void acquire();
        }
      }
    };

    const sync = () => {
      if (!suspended && document.visibilityState === "visible") {
        void acquire();
      } else {
        setStatus("paused");
        void release();
      }
    };

    const show = () => {
      suspended = false;
      sync();
    };

    const hide = () => {
      suspended = true;
      setStatus("paused");
      void release();
    };

    document.addEventListener("visibilitychange", sync);
    window.addEventListener("pageshow", show);
    window.addEventListener("pagehide", hide);
    // A user interaction can retry after a browser or battery-policy refusal.
    window.addEventListener("pointerdown", sync);
    sync();

    return () => {
      disposed = true;
      document.removeEventListener("visibilitychange", sync);
      window.removeEventListener("pageshow", show);
      window.removeEventListener("pagehide", hide);
      window.removeEventListener("pointerdown", sync);
      void release();
    };
  }, [enabled]);

  return enabled ? status : "idle";
}
