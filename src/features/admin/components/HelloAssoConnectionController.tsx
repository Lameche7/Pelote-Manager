import { useEffect, useRef, useState } from "react";
import {
  HelloAssoConnectionPanel,
  type HelloAssoConnectionView,
} from "./HelloAssoConnectionPanel";
import { helloassoConnectionService } from "@/features/admin/services/helloassoConnectionService";

// A full-page authorization avoids cross-origin popup messaging and opener
// access. The callback route will consume the tab-scoped pending state.
import { HELLOASSO_PENDING_KEY } from "@/features/admin/services/helloassoCallback";

export function HelloAssoConnectionController({ clubId }: { clubId: string }) {
  const [view, setView] = useState<HelloAssoConnectionView>({
    kind: "unavailable",
  });
  const active = useRef(false);
  const busy = useRef(false);

  useEffect(() => {
    active.current = true;
    if (helloassoConnectionService.available) {
      void helloassoConnectionService
        .status(clubId)
        .then((status) => {
          if (!active.current) return;
          setView(
            status.connected
              ? { kind: "connected", compliance: status.compliance }
              : { kind: "disconnected" },
          );
        })
        .catch(() => {
          if (active.current) setView({ kind: "error" });
        });
    }
    return () => {
      active.current = false;
    };
  }, [clubId]);

  async function connect() {
    if (!helloassoConnectionService.available || busy.current) return;
    busy.current = true;
    setView({ kind: "connecting" });
    try {
      const url = new URL(await helloassoConnectionService.begin(clubId));
      if (!active.current) return;
      const state = url.searchParams.get("state");
      if (!state || !/^[A-Za-z0-9_-]{43}$/.test(state)) {
        throw new Error("Invalid authorization");
      }
      sessionStorage.setItem(
        HELLOASSO_PENDING_KEY,
        JSON.stringify({
          clubId,
          state,
          createdAt: Date.now(),
          returnPath: window.location.pathname + window.location.search,
        }),
      );
      window.location.assign(url.toString());
    } catch {
      if (active.current) setView({ kind: "error" });
    } finally {
      busy.current = false;
    }
  }

  return (
    <HelloAssoConnectionPanel view={view} onConnect={() => void connect()} />
  );
}
