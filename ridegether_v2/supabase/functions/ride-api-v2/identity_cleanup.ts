export interface PendingIdentityCleanup {
  userId: string;
  avatarPath: string | null;
  deleteLinkedAccount: boolean;
}

export interface IdentityCleanupDeps {
  getUser(userId: string): Promise<{ isAnonymous: boolean } | null>;
  hasActiveMembership(userId: string): Promise<boolean>;
  removeAvatar(path: string): Promise<void>;
  deleteAuthUser(userId: string): Promise<void>;
  finish(userId: string): Promise<void>;
  recordFailure(userId: string, reason: string): Promise<void>;
}

function errorClass(error: unknown): string {
  if (error && typeof error === "object" && "name" in error) {
    const name = String(error.name).trim();
    if (name) return name.slice(0, 80);
  }
  return "UnknownError";
}

function assertCanonicalAvatar(item: PendingIdentityCleanup): void {
  if (item.avatarPath === null) return;
  if (item.avatarPath !== `${item.userId}/avatar.jpg`) {
    throw new DOMException("Non-canonical avatar path", "InvalidAvatarPath");
  }
}

/**
 * Processes captured cleanup work after the database transaction commits.
 * Failures leave the queue row in place so a later invocation can retry.
 */
export async function processPendingIdentityCleanup(
  deps: IdentityCleanupDeps,
  pending: PendingIdentityCleanup[],
): Promise<"complete" | "pending"> {
  let hasPendingWork = false;

  for (const item of pending) {
    try {
      if (await deps.hasActiveMembership(item.userId)) {
        hasPendingWork = true;
        continue;
      }

      // Re-read the current Auth identity after the active-ride safety check.
      // The decision never relies on identity state captured when the ride ended.
      const user = await deps.getUser(item.userId);
      if (user && !user.isAnonymous && !item.deleteLinkedAccount) {
        await deps.finish(item.userId);
        continue;
      }

      assertCanonicalAvatar(item);
      if (item.avatarPath) await deps.removeAvatar(item.avatarPath);
      if (user) await deps.deleteAuthUser(item.userId);
      await deps.finish(item.userId);
    } catch (error) {
      hasPendingWork = true;
      try {
        await deps.recordFailure(item.userId, errorClass(error));
      } catch {
        // The original queue row remains when failure recording also fails.
      }
    }
  }

  return hasPendingWork ? "pending" : "complete";
}
