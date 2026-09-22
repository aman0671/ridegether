import { assertEquals, assertRejects } from "jsr:@std/assert@1";
import {
  computeFastestRouteSummary,
  computeRouteCandidates,
  getPlace,
  parseDurationSeconds,
  type PlaceDetails,
  searchPlaces,
} from "./route_helpers.ts";

Deno.test("computeFastestRouteSummary requests one traffic-aware route", async () => {
  let request: Record<string, unknown> = {};
  let fieldMask = "";
  const fetchImpl = ((_input, init) => {
    request = JSON.parse(String(init?.body));
    fieldMask = new Headers(init?.headers).get("X-Goog-FieldMask") ?? "";
    return Promise.resolve(
      new Response(
        JSON.stringify({
          routes: [{ distanceMeters: 7400, duration: "720s" }],
        }),
        { status: 200 },
      ),
    );
  }) as typeof fetch;

  const result = await computeFastestRouteSummary(
    { lat: 12.9, lng: 77.5 },
    { lat: 13.0, lng: 77.6 },
    "TWO_WHEELER",
    "key",
    fetchImpl,
  );

  assertEquals(fieldMask, "routes.distanceMeters,routes.duration");
  assertEquals(request, {
    origin: {
      location: { latLng: { latitude: 12.9, longitude: 77.5 } },
    },
    destination: {
      location: { latLng: { latitude: 13.0, longitude: 77.6 } },
    },
    travelMode: "TWO_WHEELER",
    routingPreference: "TRAFFIC_AWARE_OPTIMAL",
    computeAlternativeRoutes: false,
    languageCode: "en-IN",
    units: "METRIC",
  });
  assertEquals(result, { distanceM: 7400, durationS: 720 });
});

Deno.test("computeFastestRouteSummary rejects an empty routes array", async () => {
  await assertRejects(() =>
    computeFastestRouteSummary(
      { lat: 12.9, lng: 77.5 },
      { lat: 13.0, lng: 77.6 },
      "DRIVE",
      "key",
      fakeFetchJson({ routes: [] }),
    )
  );
});

Deno.test("computeFastestRouteSummary rejects non-positive distance", async () => {
  await assertRejects(() =>
    computeFastestRouteSummary(
      { lat: 12.9, lng: 77.5 },
      { lat: 13.0, lng: 77.6 },
      "DRIVE",
      "key",
      fakeFetchJson({ routes: [{ distanceMeters: 0, duration: "720s" }] }),
    )
  );
});

Deno.test("computeFastestRouteSummary rejects invalid duration", async () => {
  await assertRejects(() =>
    computeFastestRouteSummary(
      { lat: 12.9, lng: 77.5 },
      { lat: 13.0, lng: 77.6 },
      "DRIVE",
      "key",
      fakeFetchJson({
        routes: [{ distanceMeters: 7400, duration: "12 minutes" }],
      }),
    )
  );
});

Deno.test("computeFastestRouteSummary rejects a non-2xx response", async () => {
  await assertRejects(() =>
    computeFastestRouteSummary(
      { lat: 12.9, lng: 77.5 },
      { lat: 13.0, lng: 77.6 },
      "DRIVE",
      "key",
      fakeFetchJson({}, false),
    )
  );
});

Deno.test('parseDurationSeconds converts "1234s" to 1234', () => {
  assertEquals(parseDurationSeconds("1234s"), 1234);
});

Deno.test("parseDurationSeconds rounds fractional seconds up", () => {
  assertEquals(parseDurationSeconds("3.5s"), 4);
  assertEquals(parseDurationSeconds("3.000000001s"), 4);
  assertEquals(parseDurationSeconds("3.000000000s"), 3);
});

Deno.test("parseDurationSeconds rejects a non-seconds duration string", () => {
  assertEquals(
    (() => {
      try {
        parseDurationSeconds("20min");
        return "did-not-throw";
      } catch {
        return "threw";
      }
    })(),
    "threw",
  );
});

const origin: PlaceDetails = {
  placeId: "origin-place",
  name: "Origin",
  lat: 1,
  lng: 2,
};
const destination: PlaceDetails = {
  placeId: "dest-place",
  name: "Destination",
  lat: 3,
  lng: 4,
};

function fakeFetchJson(body: unknown, ok = true): typeof fetch {
  return (() =>
    Promise.resolve({
      ok,
      status: ok ? 200 : 500,
      json: () => Promise.resolve(body),
    } as Response)) as typeof fetch;
}

Deno.test("computeRouteCandidates maps valid routes and converts duration", async () => {
  const fetchImpl = fakeFetchJson({
    routes: [
      {
        routeToken: "token-a",
        distanceMeters: 12500,
        duration: "1234s",
        polyline: { encodedPolyline: "encoded-a" },
      },
    ],
  });

  const candidates = await computeRouteCandidates(
    origin,
    destination,
    "DRIVE",
    "test-key",
    fetchImpl,
  );

  assertEquals(candidates, [
    {
      routeToken: "token-a",
      encodedPolyline: "encoded-a",
      distanceM: 12500,
      durationS: 1234,
    },
  ]);
});

Deno.test("computeRouteCandidates rejects routes missing routeToken or polyline", async () => {
  const fetchImpl = fakeFetchJson({
    routes: [
      {
        distanceMeters: 100,
        duration: "10s",
        polyline: { encodedPolyline: "no-token" },
      },
      { routeToken: "no-polyline", distanceMeters: 100, duration: "10s" },
      {
        routeToken: "token-b",
        distanceMeters: 500,
        duration: "60s",
        polyline: { encodedPolyline: "encoded-b" },
      },
    ],
  });

  const candidates = await computeRouteCandidates(
    origin,
    destination,
    "DRIVE",
    "test-key",
    fetchImpl,
  );

  assertEquals(candidates, [
    {
      routeToken: "token-b",
      encodedPolyline: "encoded-b",
      distanceM: 500,
      durationS: 60,
    },
  ]);
});

Deno.test("computeRouteCandidates throws when the Routes API responds with an error status", async () => {
  const fetchImpl = fakeFetchJson({}, false);
  await assertRejects(() =>
    computeRouteCandidates(origin, destination, "DRIVE", "test-key", fetchImpl)
  );
});

Deno.test("searchPlaces maps place predictions to suggestions", async () => {
  const fetchImpl = fakeFetchJson({
    suggestions: [
      {
        placePrediction: { placeId: "p1", text: { text: "221B Baker Street" } },
      },
      { placePrediction: { text: { text: "missing place id" } } },
    ],
  });

  const suggestions = await searchPlaces(
    "Baker",
    "session-1",
    undefined,
    "test-key",
    fetchImpl,
  );

  assertEquals(suggestions, [{
    placeId: "p1",
    description: "221B Baker Street",
  }]);
});

Deno.test("searchPlaces adds a 50 km soft location bias when supplied", async () => {
  let requestBody: Record<string, unknown> = {};
  const fetchImpl = ((_input, init) => {
    requestBody = JSON.parse(String(init?.body));
    return Promise.resolve(new Response(JSON.stringify({ suggestions: [] })));
  }) as typeof fetch;

  await searchPlaces(
    "MG Road",
    "session-1",
    { latitude: 12.9716, longitude: 77.5946 },
    "test-key",
    fetchImpl,
  );

  assertEquals(requestBody, {
    input: "MG Road",
    sessionToken: "session-1",
    locationBias: {
      circle: {
        center: { latitude: 12.9716, longitude: 77.5946 },
        radius: 50000,
      },
    },
  });
  assertEquals("includedRegionCodes" in requestBody, false);
  assertEquals("locationRestriction" in requestBody, false);
});

Deno.test("searchPlaces omits all geographic filters without a bias", async () => {
  let requestBody: Record<string, unknown> = {};
  const fetchImpl = ((_input, init) => {
    requestBody = JSON.parse(String(init?.body));
    return Promise.resolve(new Response(JSON.stringify({ suggestions: [] })));
  }) as typeof fetch;

  await searchPlaces("MG Road", "session-1", undefined, "test-key", fetchImpl);

  assertEquals(requestBody, { input: "MG Road", sessionToken: "session-1" });
  assertEquals("locationBias" in requestBody, false);
  assertEquals("includedRegionCodes" in requestBody, false);
  assertEquals("locationRestriction" in requestBody, false);
});

Deno.test("getPlace rejects a response missing location", async () => {
  const fetchImpl = fakeFetchJson({
    id: "p1",
    displayName: { text: "No Location" },
  });
  await assertRejects(() => getPlace("p1", "session-1", "test-key", fetchImpl));
});
Deno.test("computeRouteCandidates uses coordinates when a place id is unavailable", async () => {
  let requestBody: Record<string, unknown> | undefined;
  const fetchImpl = ((_input: string | URL | Request, init?: RequestInit) => {
    requestBody = JSON.parse(String(init?.body)) as Record<string, unknown>;
    return Promise.resolve({
      ok: true,
      status: 200,
      json: () => Promise.resolve({ routes: [] }),
    } as Response);
  }) as typeof fetch;

  await computeRouteCandidates(
    { placeId: "", name: "Current location", lat: 28.6139, lng: 77.2090 },
    destination,
    "DRIVE",
    "test-key",
    fetchImpl,
  );

  assertEquals(requestBody?.origin, {
    location: { latLng: { latitude: 28.6139, longitude: 77.2090 } },
  });
  assertEquals(requestBody?.travelMode, "DRIVE");
  assertEquals(requestBody?.routingPreference, "TRAFFIC_AWARE_OPTIMAL");
  assertEquals(requestBody?.computeAlternativeRoutes, true);
});
