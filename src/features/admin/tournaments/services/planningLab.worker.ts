import {
  simulatePlanningLab,
  type PlanningLabTournament,
} from "@/features/tournaments/domain/planningLab";
import type { PoolDraft } from "@/features/tournaments/domain/poolEngine";

type Request = {
  tournaments: PlanningLabTournament[];
  fixedPoolsByTournament?: Map<string, PoolDraft[]>;
};

self.onmessage = (event: MessageEvent<Request>) => {
  try {
    const result = simulatePlanningLab(event.data.tournaments, {
      fixedPoolsByTournament: event.data.fixedPoolsByTournament,
    });
    self.postMessage({ result });
  } catch (reason) {
    self.postMessage({
      error:
        reason instanceof Error ? reason.message : "Simulation impossible.",
    });
  }
};
