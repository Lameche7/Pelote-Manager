// Shared user authentication boundary. No secret, live client or deployment.
type AuthResult = {
  data: { user: { id: string; is_anonymous?: boolean } | null };
  error: unknown;
};

const uuid = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export function createHelloAssoUserAuthenticator(
  getUser: (token: string) => Promise<AuthResult>,
) {
  return async (request: Request): Promise<string | null> => {
    const token = request.headers
      .get("authorization")
      ?.match(/^Bearer (\S+)$/)?.[1];
    if (!token || token.length > 8192) return null;
    try {
      const { data, error } = await getUser(token);
      const user = data.user;
      if (error || !user || user.is_anonymous !== false || !uuid.test(user.id))
        return null;
      return user.id;
    } catch {
      return null;
    }
  };
}
