// Server-side Google Places (New) + Routes API helpers for the ride-api Edge Function.
// Network calls and the API key are injected so this module stays unit-testable
// without network/env permissions; the Deno.serve entrypoint in index.ts supplies both.

export type PlaceSuggestion = {
  placeId: string;
  description: string;
};

export type PlaceDetails = {
  placeId: string;
  name: string;
  lat: number;
  lng: number;
};

export type TravelMode = "DRIVE" | "TWO_WHEELER";

export type RouteCandidate = {
  routeToken: string;
  encodedPolyline: string;
  distanceM: number;
  durationS: number;
};

type FetchLike = typeof fetch;

/** Converts a Routes API duration string such as "1234s" into whole seconds. */
export function parseDurationSeconds(duration: string): number {
  const match = /^(\d+)s$/.exec(duration.trim());
  if (!match) {
    throw new Error(`Invalid duration format: ${duration}`);
  }
  return Number.parseInt(match[1], 10);
}

export async function searchPlaces(
  input: string,
  sessionToken: string,
  apiKey: string,
  fetchImpl: FetchLike = fetch,
): Promise<PlaceSuggestion[]> {
  const response = await fetchImpl(
    "https://places.googleapis.com/v1/places:autocomplete",
    {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "X-Goog-Api-Key": apiKey,
      },
      body: JSON.stringify({ input, sessionToken }),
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
): Promise<RouteCandidate[]> {
  const response = await fetchImpl(
    "https://routes.googleapis.com/directions/v2:computeRoutes",
    {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "X-Goog-Api-Key": apiKey,
        "X-Goog-FieldMask":
          "routes.routeToken,routes.distanceMeters,routes.duration,routes.polyline.encodedPolyline",
      },
      body: JSON.stringify({
        origin: routeWaypoint(origin),
        destination: routeWaypoint(destination),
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
    .map((route: Record<string, unknown>) => ({
      routeToken: route.routeToken as string,
      encodedPolyline: (route.polyline as Record<string, unknown>)
        .encodedPolyline as string,
      distanceM: Number(route.distanceMeters),
      durationS: parseDurationSeconds(route.duration as string),
    }));
}
