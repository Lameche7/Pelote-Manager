import { useQuery } from "@tanstack/react-query";
import { useLocation } from "react-router-dom";
import { useAuth } from "@/shared/hooks/useAuth";
import { licenceReadService } from "./licenceReadService";

export function useLicenceReadAccess() {
  const { user, isAuthenticated, isLoading } = useAuth();
  const { pathname } = useLocation();
  const enabled = Boolean(user?.id && isAuthenticated && !isLoading);
  const query = useQuery({
    queryKey: ["licence-read-access", user?.id, pathname],
    queryFn: () => licenceReadService.myAccess(),
    enabled,
    retry: false,
    staleTime: 0,
    gcTime: 0,
    refetchOnWindowFocus: "always",
  });
  const access =
    enabled && !query.isError && !query.isFetching ? (query.data ?? []) : [];
  return {
    access,
    canReadLicences: access.length > 0,
    loading: isLoading || (enabled && query.isFetching),
    error: enabled && query.isError,
  };
}
