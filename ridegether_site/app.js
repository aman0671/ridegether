import { createClient } from 'https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2/+esm';

const CONFIG = window.RIDEGETHER_CONFIG || {};
const supabase = CONFIG.supabaseUrl && CONFIG.supabaseKey
  ? createClient(CONFIG.supabaseUrl, CONFIG.supabaseKey, {
      auth: { persistSession: true, autoRefreshToken: true },
    })
  : null;
const $app = document.querySelector('#app');
const state = {
  screen: 'home',
  session: null,
  ride: null,
  member: null,
  members: [],
  locations: [],
  events: [],
  routePath: [],
  map: null,
  markers: new Map(),
  watchId: null,
  timers: [],
  origin: null,
  destination: null,
  lastOwnLocation: null,
  alertTimers: new Map(),
  placeEls: [],
};

function initials(name = 'R') {
  return name.split(/\s+/).map((item) => item[0]).join('').slice(0, 2).toUpperCase();
}

function esc(value = '') {
  return String(value).replace(/[&<>"']/g, (character) => ({
    '&': '&amp;',
    '<': '&lt;',
    '>': '&gt;',
    '"': '&quot;',
    "'": '&#39;',
  })[character]);
}

function rideCodeFromUrl() {
  const url = new URL(location.href);
  const searchParams = url.searchParams;
  if (searchParams.getAll('ride').length > 1) return '';
  const path = url.pathname.split('/');
  let value = searchParams.get('ride');
  if (value === null && path.length === 3 && path[1] === 'ride') {
    try { value = decodeURIComponent(path[2]); } catch { return ''; }
  }
  const code = (value || '').trim().toUpperCase();
  if (!/^[A-Z0-9]{4}-?[A-Z0-9]{4}$/.test(code)) return '';
  const normalized = code.replace('-', '');
  return `${normalized.slice(0, 4)}-${normalized.slice(4)}`;
}

function shareUrl(code) {
  return `${location.origin}/?ride=${encodeURIComponent(code)}`;
}

function clearTimers() {
  state.timers.forEach(clearInterval);
  state.timers = [];
  if (state.watchId != null) {
    navigator.geolocation?.clearWatch(state.watchId);
    state.watchId = null;
  }
}

function showError(message) {
  const notification = document.createElement('div');
  notification.className = 'card error';
  notification.textContent = message;
  $app.prepend(notification);
  setTimeout(() => notification.remove(), 4500);
}

async function ensureSession() {
  if (!supabase) {
    throw new Error('RideGether web services are not configured for this deployment.');
  }
  const { data: { session } } = await supabase.auth.getSession();
  if (session) {
    state.session = session;
    return session;
  }
  const { data, error } = await supabase.auth.signInAnonymously();
  if (error) throw new Error('Anonymous sign-in is not enabled in Supabase yet.');
  state.session = data.session;
  return data.session;
}

async function api(body) {
  await ensureSession();
  const { data, error } = await supabase.functions.invoke(
    CONFIG.apiFunction || 'ride-api-v2',
    { body },
  );
  if (error) throw error;
  if (data?.error) throw new Error(data.error);
  return data;
}

function shell(content, right = '') {
  $app.innerHTML = `<div class="shell"><header class="topbar"><div class="brand"><div class="logo">R</div>RideGether</div>${right || '<div class="pill">GROUP RIDE</div>'}</header>${content}</div>`;
}

function home() {
  clearTimers();
  state.screen = 'home';
  shell(`<main class="page"><section class="hero"><div class="eyebrow">Ride together. Stay together.</div><h1>Your group ride,<br>on one live map.</h1><p>Create a ride, share the link, and keep the group visible. RideGether helps surface regroup requests, SOS events and riders who fall behind.</p></section><div class="grid two"><button class="btn primary" id="createBtn">Create a Ride</button><button class="btn" id="joinBtn">Join a Ride</button></div><div class="card small">Live location is shared only during an active ride. Stop safely before interacting with the screen.</div><div class="small"><a href="/privacy">Privacy</a> · <a href="/terms.html">Terms</a></div></main>`);
  document.querySelector('#createBtn').onclick = () => createScreen();
  document.querySelector('#joinBtn').onclick = () => joinScreen(rideCodeFromUrl());
  if (rideCodeFromUrl()) joinScreen(rideCodeFromUrl());
}

let googleMapsLoadPromise = null;
function loadGoogle() {
  if (window.google?.maps?.importLibrary) return Promise.resolve();
  if (googleMapsLoadPromise) return googleMapsLoadPromise;
  if (!CONFIG.googleMapsKey) {
    return Promise.reject(new Error('Google Maps is not configured for this deployment.'));
  }

  googleMapsLoadPromise = new Promise((resolve, reject) => {
    window.__rgGoogleReady = () => {
      resolve();
      try { delete window.__rgGoogleReady; } catch {}
    };
    const script = document.createElement('script');
    script.async = true;
    script.defer = true;
    script.src = `https://maps.googleapis.com/maps/api/js?key=${encodeURIComponent(CONFIG.googleMapsKey)}&v=weekly&libraries=places,marker,routes&callback=__rgGoogleReady`;
    script.onerror = () => {
      googleMapsLoadPromise = null;
      reject(new Error('Google Maps failed to load'));
    };
    document.head.appendChild(script);
  });

  return googleMapsLoadPromise;
}

async function makePlacePicker(host, placeholder, onPick) {
  await loadGoogle();
  const { PlaceAutocompleteElement } = await google.maps.importLibrary('places');
  const element = new PlaceAutocompleteElement({});
  element.placeholder = placeholder;
  host.appendChild(element);
  state.placeEls.push(element);
  element.addEventListener('gmp-select', async ({ placePrediction }) => {
    const place = placePrediction.toPlace();
    await place.fetchFields({ fields: ['id', 'displayName', 'formattedAddress', 'location'] });
    onPick({
      placeId: place.id,
      name: place.formattedAddress || place.displayName || placeholder,
      location: place.location
        ? { lat: place.location.lat(), lng: place.location.lng() }
        : null,
    });
  });
}

function createScreen() {
  state.origin = null;
  state.destination = null;
  shell(`<main class="page"><button class="btn" id="back">← Back</button><div class="hero"><div class="eyebrow">Leader setup</div><h1>Create a ride</h1></div><div class="card"><div class="field"><label>Your name</label><input class="input" id="name" maxlength="40" placeholder="Ayushman"></div><div class="field"><label>Ride name (optional)</label><input class="input" id="rideName" placeholder="Sunday Sunrise Ride"></div><div class="field"><label>Start</label><div id="originPicker"></div></div><div class="field"><label>Destination</label><div id="destinationPicker"></div></div><div class="field"><label>Falling-behind threshold</label><select class="input" id="threshold"><option value="500">500 m</option><option value="800" selected>800 m</option><option value="1000">1 km</option><option value="1500">1.5 km</option></select></div><button class="btn primary" id="submit">Create Ride</button></div></main>`);
  document.querySelector('#back').onclick = home;
  makePlacePicker(document.querySelector('#originPicker'), 'Choose start', (place) => { state.origin = place; }).catch((error) => showError(error.message));
  makePlacePicker(document.querySelector('#destinationPicker'), 'Choose destination', (place) => { state.destination = place; }).catch((error) => showError(error.message));
  document.querySelector('#submit').onclick = async () => {
    const name = document.querySelector('#name').value.trim();
    if (!name) return showError('Enter your name.');
    if (!state.origin || !state.destination) return showError('Select both start and destination from Google Places.');
    const button = document.querySelector('#submit');
    button.disabled = true;
    button.textContent = 'Creating…';
    try {
      const data = await api({
        action: 'create',
        displayName: name,
        name: document.querySelector('#rideName').value.trim(),
        originPlaceId: state.origin.placeId,
        originName: state.origin.name,
        destinationPlaceId: state.destination.placeId,
        destinationName: state.destination.name,
        behindThresholdM: Number(document.querySelector('#threshold').value),
      });
      state.ride = data.ride;
      state.member = data.member;
      history.replaceState({}, '', `/?ride=${encodeURIComponent(state.ride.code)}`);
      waitingRoom();
    } catch (error) {
      showError(error.message);
    } finally {
      button.disabled = false;
      button.textContent = 'Create Ride';
    }
  };
}

function joinScreen(prefill = '') {
  shell(`<main class="page"><button class="btn" id="back">← Back</button><div class="hero"><div class="eyebrow">Join your group</div><h1>Join a ride</h1></div><div class="card"><div class="field"><label>Ride code</label><input class="input" id="code" value="${esc(prefill)}" placeholder="ABCD-2345"></div><button class="btn" id="preview">Find Ride</button><div id="previewBox"></div></div></main>`);
  document.querySelector('#back').onclick = home;
  document.querySelector('#preview').onclick = async () => {
    try {
      const code = document.querySelector('#code').value.trim().toUpperCase();
      const data = await api({ action: 'preview', code });
      document.querySelector('#previewBox').innerHTML = `<div class="card success"><b>${esc(data.ride.name)}</b><div class="small">${esc(data.ride.destinationName)} · Leader: ${esc(data.ride.leaderDisplayName)} · ${data.ride.memberCount} joined</div><div class="field"><label>Your name</label><input class="input" id="joinName" maxlength="40" placeholder="Your name"></div><button class="btn primary" id="joinNow">Join Ride</button></div>`;
      document.querySelector('#joinNow').onclick = async () => {
        try {
          const joined = await api({ action: 'join', code, displayName: document.querySelector('#joinName').value.trim() });
          state.ride = joined.ride;
          state.member = joined.member;
          history.replaceState({}, '', `/?ride=${encodeURIComponent(state.ride.code)}`);
          waitingRoom();
        } catch (error) {
          showError(error.message);
        }
      };
    } catch (error) {
      showError(error.message);
    }
  };
  if (prefill) setTimeout(() => document.querySelector('#preview')?.click(), 50);
}

async function refreshState() {
  if (!state.ride?.id) return null;
  const data = await api({ action: 'state', rideId: state.ride.id });
  state.ride = data.ride;
  state.members = data.members;
  state.locations = data.locations;
  state.events = data.events;
  const me = state.members.find((member) => member.id === data.myMemberId);
  if (me) state.member = me;
  return data;
}

async function waitingRoom() {
  clearTimers();
  state.screen = 'waiting';
  try { await refreshState(); } catch {}
  const isLeader = state.member?.role === 'leader';
  shell(`<main class="page"><div class="hero"><div class="eyebrow">Waiting room</div><h1>${esc(state.ride?.name || 'Group Ride')}</h1><p>${esc(state.ride?.destination_name || state.ride?.destinationName || '')}</p></div><div class="card"><div class="row between"><div><div class="eyebrow">Ride code</div><div style="font-size:28px;font-weight:900;letter-spacing:.08em">${esc(state.ride.code)}</div></div><button class="btn" id="share">Share</button></div></div><div class="card"><div class="row between"><b>Riders</b><span class="small" id="memberCount"></span></div><div id="members"></div></div><div class="grid two">${isLeader ? '<button class="btn primary" id="start">Start Ride</button>' : ''}<button class="btn danger" id="leave">${isLeader ? 'Cancel Ride' : 'Leave Ride'}</button></div></main>`);
  document.querySelector('#share').onclick = async () => {
    const url = shareUrl(state.ride.code);
    if (navigator.share) await navigator.share({ title: 'Join my RideGether ride', url });
    else {
      await navigator.clipboard.writeText(url);
      alert('Link copied');
    }
  };
  if (isLeader) document.querySelector('#start').onclick = async () => {
    try {
      await api({ action: 'start', rideId: state.ride.id });
      state.ride.status = 'active';
      liveRide();
    } catch (error) { showError(error.message); }
  };
  document.querySelector('#leave').onclick = async () => {
    try {
      if (isLeader) await api({ action: 'end', rideId: state.ride.id });
      else await api({ action: 'leave', rideId: state.ride.id });
      history.replaceState({}, '', location.pathname);
      home();
    } catch (error) { showError(error.message); }
  };
  const render = () => {
    document.querySelector('#memberCount').textContent = `${state.members.length} joined`;
    document.querySelector('#members').innerHTML = state.members.map((member) => `<div class="member"><div class="row"><div class="avatar">${initials(member.display_name)}</div><div><b>${esc(member.display_name)}</b>${member.role === 'leader' ? ' <span class="role">LEADER</span>' : ''}</div></div><span class="small">${member.last_seen_at ? 'seen recently' : 'waiting'}</span></div>`).join('');
  };
  render();
  state.timers.push(setInterval(async () => {
    try {
      await refreshState();
      if (state.ride.status === 'active') return liveRide();
      if (state.ride.status === 'ended') return home();
      render();
    } catch {}
  }, 3000));
}

function meters(a, b) {
  const radius = 6371000;
  const p = Math.PI / 180;
  const dLat = (b.lat - a.lat) * p;
  const dLng = (b.lng - a.lng) * p;
  const x = Math.sin(dLat / 2) ** 2 + Math.cos(a.lat * p) * Math.cos(b.lat * p) * Math.sin(dLng / 2) ** 2;
  return 2 * radius * Math.asin(Math.sqrt(x));
}

function routeProgress(point, path) {
  if (!point || path.length < 2) return null;
  let best = { d: Infinity, along: 0 };
  let cumulative = 0;
  for (let i = 0; i < path.length - 1; i++) {
    const a = path[i];
    const b = path[i + 1];
    const lat0 = ((a.lat + b.lat) / 2) * Math.PI / 180;
    const kx = 111320 * Math.cos(lat0);
    const ky = 110540;
    const ax = a.lng * kx;
    const ay = a.lat * ky;
    const bx = b.lng * kx;
    const by = b.lat * ky;
    const px = point.lng * kx;
    const py = point.lat * ky;
    const dx = bx - ax;
    const dy = by - ay;
    const lengthSquared = dx * dx + dy * dy;
    const t = lengthSquared ? Math.max(0, Math.min(1, ((px - ax) * dx + (py - ay) * dy) / lengthSquared)) : 0;
    const qx = ax + t * dx;
    const qy = ay + t * dy;
    const distance = Math.hypot(px - qx, py - qy);
    const segment = meters(a, b);
    if (distance < best.d) best = { d: distance, along: cumulative + t * segment };
    cumulative += segment;
  }
  return { distanceFromRouteM: best.d, distanceAlongRouteM: best.along };
}

async function setupMap() {
  await loadGoogle();
  const [{ Map }, { AdvancedMarkerElement }, { Route }, { LatLngBounds }] = await Promise.all([
    google.maps.importLibrary('maps'),
    google.maps.importLibrary('marker'),
    google.maps.importLibrary('routes'),
    google.maps.importLibrary('core'),
  ]);
  const map = new Map(document.querySelector('#map'), {
    mapId: CONFIG.mapId,
    zoom: 11,
    center: { lat: 20.5937, lng: 78.9629 },
    mapTypeControl: false,
    streetViewControl: false,
    fullscreenControl: false,
  });
  state.map = map;
  try {
    const { routes } = await Route.computeRoutes({
      origin: state.ride.origin_name,
      destination: state.ride.destination_name,
      travelMode: 'TWO_WHEELER',
      fields: ['path', 'distanceMeters', 'durationMillis'],
    });
    if (routes?.[0]?.path) {
      state.routePath = routes[0].path.map((point) => ({ lat: point.lat(), lng: point.lng() }));
      routes[0].createPolylines().forEach((polyline) => polyline.setMap(map));
      const bounds = new LatLngBounds();
      state.routePath.forEach((point) => bounds.extend(point));
      map.fitBounds(bounds);
    }
  } catch (error) {
    console.warn('two wheeler route failed, trying driving', error);
    try {
      const { routes } = await Route.computeRoutes({
        origin: state.ride.origin_name,
        destination: state.ride.destination_name,
        travelMode: 'DRIVING',
        fields: ['path'],
      });
      if (routes?.[0]?.path) {
        state.routePath = routes[0].path.map((point) => ({ lat: point.lat(), lng: point.lng() }));
        routes[0].createPolylines().forEach((polyline) => polyline.setMap(map));
      }
    } catch {}
  }
  state.AdvancedMarkerElement = AdvancedMarkerElement;
}

function markerContent(member, kind = '') {
  const element = document.createElement('div');
  element.className = `marker ${member.role === 'leader' ? 'leader' : ''} ${kind}`;
  element.textContent = initials(member.display_name);
  return element;
}

function renderMarkers() {
  if (!state.map || !state.AdvancedMarkerElement) return;
  const now = Date.now();
  for (const member of state.members) {
    const location = state.locations.find((item) => item.member_id === member.id);
    if (!location) continue;
    const age = now - new Date(location.recorded_at).getTime();
    const sos = state.events.some((event) => event.member_id === member.id && event.type === 'sos' && !event.resolved_at);
    const kind = sos ? 'sos' : age > 30000 ? 'stale' : '';
    let marker = state.markers.get(member.id);
    if (!marker) {
      marker = new state.AdvancedMarkerElement({
        map: state.map,
        position: { lat: location.latitude, lng: location.longitude },
        content: markerContent(member, kind),
        title: member.display_name,
      });
      state.markers.set(member.id, marker);
    } else {
      marker.position = { lat: location.latitude, lng: location.longitude };
      marker.content = markerContent(member, kind);
    }
  }
}

function renderRiderSheet() {
  const box = document.querySelector('#riderSheet');
  if (!box) return;
  const leader = state.members.find((member) => member.role === 'leader');
  const leaderLoc = state.locations.find((location) => location.member_id === leader?.id);
  const leaderProgress = leaderLoc
    ? routeProgress({ lat: leaderLoc.latitude, lng: leaderLoc.longitude }, state.routePath)
    : null;
  box.innerHTML = `<div class="row between"><b>Riders</b><button class="btn" id="closeSheet">Close</button></div>` + state.members.map((member) => {
    const location = state.locations.find((item) => item.member_id === member.id);
    const progress = location
      ? routeProgress({ lat: location.latitude, lng: location.longitude }, state.routePath)
      : null;
    const behind = leaderProgress && progress
      ? Math.max(0, leaderProgress.distanceAlongRouteM - progress.distanceAlongRouteM)
      : null;
    return `<div class="member"><div><b>${esc(member.display_name)}</b>${member.role === 'leader' ? ' <span class="role">LEADER</span>' : ''}<div class="small">${location ? `${Math.round((location.speed_mps || 0) * 3.6)} km/h · ${behind != null ? Math.round(behind) + ' m behind' : 'location live'}` : 'No location yet'}</div></div></div>`;
  }).join('');
  document.querySelector('#closeSheet').onclick = () => box.classList.add('hidden');
}

function renderAlertSheet() {
  const box = document.querySelector('#alertSheet');
  if (!box) return;
  box.innerHTML = `<div class="row between"><b>Alerts</b><button class="btn" id="closeAlerts">Close</button></div>` + (state.events.length
    ? state.events.map((event) => {
      const member = state.members.find((item) => item.id === event.member_id);
      return `<div class="alert ${event.severity === 'emergency' ? 'emergency' : event.severity === 'warning' ? 'warning' : ''}"><b>${event.type === 'sos' ? '🆘 ' : event.severity === 'warning' ? '⚠️ ' : ''}${esc(member?.display_name || 'Rider')} — ${esc(event.type.replace('_', ' '))}</b><div class="small">${esc(event.message || '')}</div></div>`;
    }).join('')
    : '<div class="small">No active alerts.</div>');
  document.querySelector('#closeAlerts').onclick = () => box.classList.add('hidden');
}

async function evaluateSafety() {
  if (state.member?.role !== 'leader' || !state.routePath.length) return;
  const leaderLoc = state.locations.find((location) => location.member_id === state.member.id);
  const leaderProgress = leaderLoc
    ? routeProgress({ lat: leaderLoc.latitude, lng: leaderLoc.longitude }, state.routePath)
    : null;
  if (!leaderProgress) return;
  const threshold = state.ride.behind_threshold_m || 800;
  for (const member of state.members.filter((item) => item.id !== state.member.id)) {
    const location = state.locations.find((item) => item.member_id === member.id);
    if (!location) continue;
    const progress = routeProgress({ lat: location.latitude, lng: location.longitude }, state.routePath);
    if (!progress || progress.distanceFromRouteM > 500) continue;
    const behind = Math.max(0, leaderProgress.distanceAlongRouteM - progress.distanceAlongRouteM);
    const key = `behind:${member.id}`;
    const existing = state.events.find((event) => event.type === 'falling_behind' && event.member_id === member.id && !event.resolved_at);
    if (behind > threshold) {
      if (!state.alertTimers.has(key)) state.alertTimers.set(key, Date.now());
      if (Date.now() - state.alertTimers.get(key) >= 15000 && !existing) {
        await api({ action: 'event', rideId: state.ride.id, memberId: member.id, type: 'falling_behind', message: `${Math.round(behind)} m behind the leader` });
        state.alertTimers.delete(key);
      }
    } else {
      state.alertTimers.delete(key);
      if (existing && behind < 600) await api({ action: 'resolve', eventId: existing.id });
    }
  }
}

function startLocation() {
  if (!navigator.geolocation) return showError('Geolocation is unavailable in this browser.');
  if (state.watchId != null) return;
  let lastSend = 0;
  state.watchId = navigator.geolocation.watchPosition(async (position) => {
    const now = Date.now();
    state.lastOwnLocation = { lat: position.coords.latitude, lng: position.coords.longitude };
    if (now - lastSend < 4000) return;
    lastSend = now;
    try {
      await api({
        action: 'location',
        rideId: state.ride.id,
        lat: position.coords.latitude,
        lng: position.coords.longitude,
        speedMps: position.coords.speed,
        headingDeg: position.coords.heading,
        accuracyM: position.coords.accuracy,
      });
    } catch (error) {
      console.warn(error);
    }
  }, () => showError('Location permission is required for live tracking.'), {
    enableHighAccuracy: true,
    maximumAge: 2000,
    timeout: 12000,
  });
}

async function liveRide() {
  clearTimers();
  state.screen = 'live';
  try { await refreshState(); } catch (error) { return showError(error.message); }
  shell(`<main class="map-page"><div id="map" class="map"></div><div class="map-ui"><div class="map-card"><b>${esc(state.ride.name || 'Live Ride')}</b><div class="small">${esc(state.ride.destination_name)}</div></div><div class="map-card"><button class="btn" id="ridersBtn">Riders</button> <button class="btn" id="alertsBtn">Alerts</button></div></div><div id="riderSheet" class="sheet hidden"></div><div id="alertSheet" class="sheet hidden"></div><div class="bottom"><div class="row between" style="margin-bottom:8px"><div><b>Live ride</b><div class="small" id="statusText">Location sharing ready</div></div>${state.member.role === 'leader' ? '<button class="btn danger" id="endRide">End</button>' : ''}</div><div class="actions"><button class="btn" id="talk">💬 Talk</button><button class="btn" id="regroup">🤝 Regroup</button><button class="btn danger" id="sos">🆘 SOS</button></div></div></main>`, '<div class="pill">● LIVE</div>');
  await setupMap();
  renderMarkers();
  renderRiderSheet();
  renderAlertSheet();
  document.querySelector('#ridersBtn').onclick = () => {
    renderRiderSheet();
    document.querySelector('#riderSheet').classList.remove('hidden');
  };
  document.querySelector('#alertsBtn').onclick = () => {
    renderAlertSheet();
    document.querySelector('#alertSheet').classList.remove('hidden');
  };
  document.querySelector('#talk').onclick = () => sendSignal('talk', 'Please call me when safe.');
  document.querySelector('#regroup').onclick = () => sendSignal('regroup', 'Please wait and regroup.');
  document.querySelector('#sos').onclick = showSOS;
  if (state.member.role === 'leader') {
    document.querySelector('#endRide').onclick = async () => {
      if (confirm('End this ride for everyone?')) {
        await api({ action: 'end', rideId: state.ride.id });
        home();
      }
    };
  }
  if (confirm('Share your live location with riders in this ride?')) startLocation();
  else document.querySelector('#statusText').textContent = 'Location not shared';
  state.timers.push(setInterval(async () => {
    try {
      await refreshState();
      if (state.ride.status === 'ended') return home();
      renderMarkers();
      renderRiderSheet();
      renderAlertSheet();
      await evaluateSafety();
    } catch (error) {
      console.warn(error);
    }
  }, 4000));
}

async function sendSignal(type, message) {
  try {
    await api({ action: 'event', rideId: state.ride.id, type, message });
    await refreshState();
    renderAlertSheet();
  } catch (error) {
    showError(error.message);
  }
}

function showSOS() {
  const modal = document.createElement('div');
  modal.className = 'modal';
  modal.innerHTML = `<div class="card"><h2>Send SOS?</h2><p class="small">This alerts everyone in the ride. It does not contact emergency services.</p><div class="stack"><button class="btn danger" data-r="Mechanical issue">🔧 Mechanical issue</button><button class="btn danger" data-r="Medical issue">🩹 Medical issue</button><button class="btn danger" data-r="Other emergency">⚠️ Other emergency</button><button class="btn" id="cancelSos">Cancel</button></div></div>`;
  document.body.appendChild(modal);
  modal.querySelector('#cancelSos').onclick = () => modal.remove();
  modal.querySelectorAll('[data-r]').forEach((button) => {
    button.onclick = async () => {
      try {
        await api({
          action: 'event',
          rideId: state.ride.id,
          type: 'sos',
          message: button.dataset.r,
          lat: state.lastOwnLocation?.lat ?? null,
          lng: state.lastOwnLocation?.lng ?? null,
        });
        modal.remove();
        await refreshState();
        renderAlertSheet();
        document.querySelector('#alertSheet').classList.remove('hidden');
      } catch (error) {
        showError(error.message);
      }
    };
  });
}

window.addEventListener('beforeunload', clearTimers);
home();
