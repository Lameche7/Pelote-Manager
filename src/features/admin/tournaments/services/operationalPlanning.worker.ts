import {
  generateAdvancedPlanningProposal,
  type GeneratePlanningOptions,
  type PlanningAssignment,
} from "@/features/tournaments/domain/planningEngine";

type Request = Omit<GeneratePlanningOptions, "random"> & {
  incumbent?: PlanningAssignment[];
};

self.onmessage = (event: MessageEvent<Request>) => {
  try {
    self.postMessage({ result: generateAdvancedPlanningProposal(event.data) });
  } catch (reason) {
    self.postMessage({
      error: reason instanceof Error ? reason.message : "Calcul impossible.",
    });
  }
};
