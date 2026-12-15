// Server-side Google Places (New) + Routes API helpers for the ride-api Edge Function.
// Network calls and the API key are injected so this module stays unit-testable
// without network/env permissions; the Deno.serve entrypoint in index.ts supplies both.

export type PlaceSuggestion = {
  placeId: string;
  description: string;
};

export type PlaceSearchBias = {
  latitude: number;
  longitude: number;
};

export type PlaceDetails = {
  placeId: string;
  name: string;
  lat: number;
  lng: number;
};

export type TravelMode = "DRIVE" | "TWO_WHEELER";

export type LatLng = { lat: number; lng: number };

export type FastestRouteSummary = { distanceM: number; durationS: number };

export type RouteCandidate = {
  routeToken: string;
  encodedPolyline: string;
  distanceM: number;
  durationS: number;
  legDurationsS?: number[];
};

type FetchLike = typeof fetch;

function coordinateWaypoint(point: LatLng): Record<string, unknown> {
  return {
    location: {
      latLng: { latitude: point.lat, longitude: point.lng },
    },
  };
}

/** Converts a Routes API protobuf Duration to whole seconds, rounding up so
 * the integer ETA never understates a fractional duration. */
export function parseDurationSeconds(duration: string): number {
  const match = /^(\d+)(?:\.(\d{1,9}))?s$/.exec(duration.trim());
  if (!match) {
    throw new Error(`Invalid duration format: ${duration}`);
  }
  const wholeSeconds = Number.parseInt(match[1], 10);
  return wholeSeconds + (/[1-9]/.test(match[2] ?? "") ? 1 : 0);
}

export async function computeFastestRouteSummary(
  origin: LatLng,
  destination: LatLng,
  travelMode: TravelMode,
  apiKey: string,
  fetchImpl: FetchLike = fetch,
): Promise<FastestRouteSummary> {
  const response = await fetchImpl(
    "https://routes.googleapis.com/directions/v2:computeRoutes",
    {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "X-Goog-Api-Key": apiKey,
        "X-Goog-FieldMask": "routes.distanceMeters,routes.duration",
      },
      body: JSON.stringify({
        origin: coordinateWaypoint(origin),
        destination: coordinateWaypoint(destination),
        travelMode,
        routingPreference: "TRAFFIC_AWARE_OPTIMAL",
        computeAlternativeRoutes: false,
        languageCode: "en-IN",
        units: "METRIC",
      }),
    },
  );
  if (!response.ok) {
    throw new Error(
      `Routes computeRoutes failed with status ${response.status}`,
    );
  }

  const data = await response.json();
  const firstRoute = Array.isArray(data.routes)
    ? data.routes[0] as Record<string, unknown> | undefined
    : undefined;
  const distanceM = firstRoute?.distanceMeters;
  const duration = firstRoute?.duration;
  if (
    typeof distanceM !== "number" || !Number.isInteger(distanceM) ||
    distanceM <= 0 || typeof duration !== "string"
  ) {
    throw new Error("Routes response missing a valid first route");
  }
  const durationS = parseDurationSeconds(duration);
  if (durationS <= 0) {
    throw new Error("Routes response missing a valid first route");
  }
  return { distanceM, durationS };
}

export async function searchPlaces(
  input: string,
  sessionToken: string,
  bias: PlaceSearchBias | undefined,
  apiKey: string,
  fetchImpl: FetchLike = fetch,
): Promise<PlaceSuggestion[]> {
  const body: Record<string, unknown> = { input, sessionToken };
  if (bias) {
    body.locationBias = {
      circle: {
        center: bias,
        radius: 50000,
      },
    };
  }
  const response = await fetchImpl(
    "https://places.googleapis.com/v1/places:autocomplete",
    {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "X-Goog-Api-Key": apiKey,
      },
      body: JSON.stringify(body),
    },
  );
  if (!response.ok) {
    throw new Error(
      `Places autocomplete failed with status ${response.status}`,
    );
  }
  const data = await response.json();
  const suggestions = Array.isArray(data.suggestions) ? data.suggestions : [];
  return suggestions
    .map((entry: Record<string, unknown>) =>
      entry.placePrediction as Record<string, unknown> | undefined
    )
    .filter(
      (
        prediction: Record<string, unknown> | undefined,
      ): prediction is Record<string, unknown> =>
        Boolean(prediction?.placeId) &&
        Boolean(
          (prediction?.text as Record<string, unknown> | undefined)?.text,
        ),
    )
    .map((prediction: Record<string, unknown>) => ({
      placeId: prediction.placeId as string,
      description: (prediction.text as Record<string, unknown>).text as string,
    }));
}

export async function searchPlacesAlongRoute(
  input: string,
  encodedPolyline: string,
  origin: LatLng,
  apiKey: string,
  fetchImpl: FetchLike = fetch,
): Promise<PlaceDetails[]> {
  const response = await fetchImpl(
    "https://places.googleapis.com/v1/places:searchText",
    {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "X-Goog-Api-Key": apiKey,
        "X-Goog-FieldMask": "places.id,places.displayName,places.location",
      },
      body: JSON.stringify({
        textQuery: input,
        pageSize: 5,
        languageCode: "en",
        searchAlongRouteParameters: { polyline: { encodedPolyline } },
        routingParameters: {
          origin: { latitude: origin.lat, longitude: origin.lng },
        },
      }),
    },
  );
  if (!response.ok) {
    throw new Error(
      `Places along-route search failed with status ${response.status}`,
    );
  }
  const data = await response.json();
  const results: PlaceDetails[] = [];
  for (const place of Array.isArray(data.places) ? data.places : []) {
    const lat = place?.location?.latitude;
    const lng = place?.location?.longitude;
    const name = place?.displayName?.text;
    if (
      typeof place?.id !== "string" || !place.id ||
      typeof name !== "string" || !name.trim() ||
      typeof lat !== "number" || !Number.isFinite(lat) || Math.abs(lat) > 90 ||
      typeof lng !== "number" || !Number.isFinite(lng) || Math.abs(lng) > 180
    ) continue;
    if (!results.some((result) => result.placeId === place.id)) {
      results.push({ placeId: place.id, name, lat, lng });
    }
    if (results.length === 5) break;
  }
  return results;
}

export async function getPlace(
  placeId: string,
  sessionToken: string,
  apiKey: string,
  fetchImpl: FetchLike = fetch,
): Promise<PlaceDetails> {
  const response = await fetchImpl(
    `https://places.googleapis.com/v1/places/${
      encodeURIComponent(placeId)
    }?sessionToken=${encodeURIComponent(sessionToken)}`,
    {
      method: "GET",
      headers: {
        "X-Goog-Api-Key": apiKey,
        "X-Goog-FieldMask": "id,displayName,location",
      },
    },
  );
  if (!response.ok) {
    throw new Error(`Place details failed with status ${response.status}`);
  }
  const data = await response.json();
  if (!data.location || typeof data.location.latitude !== "number") {
    throw new Error("Place details response missing location");
  }
  return {
    placeId: (data.id as string | undefined) ?? placeId,
    name: (data.displayName as Record<string, unknown> | undefined)
      ?.text as string ?? "",
    lat: data.location.latitude as number,
    lng: data.location.longitude as number,
  };
}

function routeWaypoint(place: PlaceDetails): Record<string, unknown> {
  if (place.placeId.trim()) return { placeId: place.placeId };
  return {
    location: {
      latLng: { latitude: place.lat, longitude: place.lng },
    },
  };
}
export async function computeRouteCandidates(
  origin: PlaceDetails,
  destination: PlaceDetails,
  travelMode: TravelMode,
  apiKey: string,
  fetchImpl: FetchLike = fetch,
  intermediates: PlaceDetails[] = [],
): Promise<RouteCandidate[]> {
  const response = await fetchImpl(
    "https://routes.googleapis.com/directions/v2:computeRoutes",
    {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "X-Goog-Api-Key": apiKey,
        "X-Goog-FieldMask":
          "routes.routeToken,routes.distanceMeters,routes.duration,routes.legs.duration,routes.polyline.encodedPolyline",
      },
      body: JSON.stringify({
        origin: routeWaypoint(origin),
        destination: routeWaypoint(destination),
        ...(intermediates.length > 0
          ? {
            intermediates: intermediates.map((stop) => ({
              location: {
                latLng: { latitude: stop.lat, longitude: stop.lng },
              },
            })),
          }
          : {}),
        travelMode,
        // Match the exhaustive live-traffic routing mode used by the Google
        // Maps website and mobile app. TRAFFIC_AWARE applies latency-saving
        // optimizations that can return a different route set.
        routingPreference: "TRAFFIC_AWARE_OPTIMAL",
        computeAlternativeRoutes: true,
        languageCode: "en-IN",
        units: "METRIC",
      }),
    },
  );
  if (!response.ok) {
    throw new Error(
      `Routes computeRoutes failed with status ${response.status}`,
    );
  }
  const data = await response.json();
  const routes = Array.isArray(data.routes) ? data.routes : [];
  return routes
    .filter((route: Record<string, unknown>) =>
      Boolean(route.routeToken) &&
      Boolean(
        (route.polyline as Record<string, unknown> | undefined)
          ?.encodedPolyline,
      )
    )
    .map((route: Record<string, unknown>) => {
      const legs = Array.isArray(route.legs) ? route.legs : [];
      let legDurationsS: number[] | undefined;
      if (legs.length === intermediates.length + 1) {
        const durations = legs.map((leg: Record<string, unknown>) => {
          if (typeof leg.duration !== "string") return null;
          try {
            const seconds = parseDurationSeconds(leg.duration);
            return seconds > 0 ? seconds : null;
          } catch {
            return null;
          }
        });
        if (durations.every((seconds): seconds is number => seconds !== null)) {
          legDurationsS = durations;
        }
      }
      return {
        routeToken: route.routeToken as string,
        encodedPolyline: (route.polyline as Record<string, unknown>)
          .encodedPolyline as string,
        distanceM: Number(route.distanceMeters),
        durationS: parseDurationSeconds(route.duration as string),
        ...(legDurationsS ? { legDurationsS } : {}),
      };
    });
}
