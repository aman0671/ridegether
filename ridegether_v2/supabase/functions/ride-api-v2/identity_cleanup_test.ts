import { assertEquals } from "jsr:@std/assert@1";
import {
  type IdentityCleanupDeps,
  type PendingIdentityCleanup,
  processPendingIdentityCleanup,
} from "./identity_cleanup.ts";

class FakeIdentityCleanupDeps implements IdentityCleanupDeps {
  users = new Map<string, { isAnonymous: boolean }>();
  activeUsers = new Set<string>();
  failAvatarFor = new Set<string>();
  failAuthFor = new Set<string>();
  operations: string[] = [];
  failures: Array<{ userId: string; reason: string }> = [];

  getUser(userId: string): Promise<{ isAnonymous: boolean } | null> {
    this.operations.push(`get:${userId}`);
    return Promise.resolve(this.users.get(userId) ?? null);
  }

  hasActiveMembership(userId: string): Promise<boolean> {
    this.operations.push(`active:${userId}`);
    return Promise.resolve(this.activeUsers.has(userId));
  }

  removeAvatar(path: string): Promise<void> {
    this.operations.push(`avatar:${path}`);
    if (this.failAvatarFor.has(path)) {
      return Promise.reject(
        new DOMException("private storage detail", "StorageError"),
      );
    }
    return Promise.resolve();
  }

  deleteAuthUser(userId: string): Promise<void> {
    this.operations.push(`auth:${userId}`);
    if (this.failAuthFor.has(userId)) {
      return Promise.reject(
        new DOMException("private auth detail", "AuthError"),
      );
    }
    this.users.delete(userId);
    return Promise.resolve();
  }

  finish(userId: string): Promise<void> {
    this.operations.push(`finish:${userId}`);
    return Promise.resolve();
  }

  recordFailure(userId: string, reason: string): Promise<void> {
    this.failures.push({ userId, reason });
    return Promise.resolve();
  }
}

function pending(
  userId: string,
  overrides: Partial<PendingIdentityCleanup> = {},
): PendingIdentityCleanup {
  return {
    userId,
    avatarPath: `${userId}/avatar.jpg`,
    deleteLinkedAccount: false,
    ...overrides,
  };
}

Deno.test("automatic cleanup removes an inactive anonymous identity in storage-before-auth order", async () => {
  const deps = new FakeIdentityCleanupDeps();
  deps.users.set("guest-1", { isAnonymous: true });

  const result = await processPendingIdentityCleanup(deps, [
    pending("guest-1"),
  ]);

  assertEquals(result, "complete");
  assertEquals(deps.operations, [
    "active:guest-1",
    "get:guest-1",
    "avatar:guest-1/avatar.jpg",
    "auth:guest-1",
    "finish:guest-1",
  ]);
});

Deno.test("automatic cleanup retains a linked account and its avatar", async () => {
  const deps = new FakeIdentityCleanupDeps();
  deps.users.set("linked-1", { isAnonymous: false });

  const result = await processPendingIdentityCleanup(deps, [
    pending("linked-1"),
  ]);

  assertEquals(result, "complete");
  assertEquals(deps.operations, [
    "active:linked-1",
    "get:linked-1",
    "finish:linked-1",
  ]);
});

Deno.test("cleanup defers a guest that is still referenced by an active ride", async () => {
  const deps = new FakeIdentityCleanupDeps();
  deps.users.set("guest-1", { isAnonymous: true });
  deps.activeUsers.add("guest-1");

  const result = await processPendingIdentityCleanup(deps, [
    pending("guest-1"),
  ]);

  assertEquals(result, "pending");
  assertEquals(deps.operations, ["active:guest-1"]);
  assertEquals(deps.failures, []);
});

Deno.test("explicit deletion removes a linked account after responsibilities are cleared", async () => {
  const deps = new FakeIdentityCleanupDeps();
  deps.users.set("linked-1", { isAnonymous: false });

  const result = await processPendingIdentityCleanup(deps, [
    pending("linked-1", { deleteLinkedAccount: true }),
  ]);

  assertEquals(result, "complete");
  assertEquals(deps.operations, [
    "active:linked-1",
    "get:linked-1",
    "avatar:linked-1/avatar.jpg",
    "auth:linked-1",
    "finish:linked-1",
  ]);
});

Deno.test("storage and Auth failures preserve the queue with only an error class", async () => {
  for (const failure of ["storage", "auth"] as const) {
    const deps = new FakeIdentityCleanupDeps();
    deps.users.set("guest-1", { isAnonymous: true });
    if (failure === "storage") {
      deps.failAvatarFor.add("guest-1/avatar.jpg");
    } else {
      deps.failAuthFor.add("guest-1");
    }

    const result = await processPendingIdentityCleanup(deps, [
      pending("guest-1"),
    ]);

    assertEquals(result, "pending");
    assertEquals(deps.operations.includes("finish:guest-1"), false);
    assertEquals(deps.failures, [{
      userId: "guest-1",
      reason: failure === "storage" ? "StorageError" : "AuthError",
    }]);
    assertEquals(JSON.stringify(deps.failures).includes("private"), false);
  }
});
