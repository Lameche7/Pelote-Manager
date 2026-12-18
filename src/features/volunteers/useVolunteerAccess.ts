import { useQuery } from "@tanstack/react-query";
import { useLocation } from "react-router-dom";
import { useAuth } from "@/shared/hooks/useAuth";
import { volunteerService } from "./volunteerService";

export function useVolunteerAccess() {
  const { user, isAuthenticated, isLoading } = useAuth();
  const { pathname } = useLocation();
  const enabled = Boolean(user?.id && isAuthenticated && !isLoading);
  const query = useQuery({
    queryKey: ["my-volunteer-access", user?.id, pathname],
    queryFn: () => volunteerService.myAccess(),
    enabled,
    retry: false,
    refetchOnMount: true,
    refetchOnWindowFocus: "always",
    staleTime: 10000,
  });
  // Don't show an old account's cached access or access after a failed refresh.
  const access =
    enabled && !query.isError && !query.isFetching ? (query.data ?? []) : [];
  return {
    access,
    canAccess: access.length > 0,
    loading: isLoading || (enabled && query.isFetching),
    error: enabled && query.isError,
  };
}
