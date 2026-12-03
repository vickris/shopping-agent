import {useCallback, useEffect, useEffectEvent, useRef, useState} from 'react';
import {AppState} from 'react-native';
import * as SecureStore from 'expo-secure-store';
import * as Location from 'expo-location';
import * as Haptics from 'expo-haptics';
import {setAudioModeAsync, useAudioPlayer} from 'expo-audio';
import {APIError, acknowledgeOffers, liveOffers, request, serverURL, unannouncedOffers} from './api';
import type {AccountProfile, Job, Offer, Rider, Session, MatchingStatus} from './api';
import type {JobAction} from './components/JobDetail';
import {SESSION_STORAGE} from './session';
import {backgroundDeliveryAvailable, restoreBackgroundDelivery, startBackgroundDelivery, stopBackgroundDelivery} from './backgroundDelivery';
import type {DeliverySession} from './deliveryLocation';

const STORAGE = SESSION_STORAGE;
const keychain = {keychainAccessible: SecureStore.AFTER_FIRST_UNLOCK_THIS_DEVICE_ONLY};
const DEFAULT_SERVER = process.env.EXPO_PUBLIC_API_URL || 'https://deal-agent-beta.onrender.com';

export function useRiderSession() {
  const [server, setServer] = useState(DEFAULT_SERVER);
  const [account, setAccount] = useState<AccountProfile | null>(null);
  const [accountLoading, setAccountLoading] = useState(false);
  const [session, setSession] = useState<Session | null>(null);
  const [rider, setRider] = useState<Rider | null>(null);
  const [offers, setOffers] = useState<Offer[]>([]);
  const [matching, setMatching] = useState<MatchingStatus | undefined>();
  const [jobs, setJobs] = useState<Job[]>([]);
  const [message, setMessage] = useState('');
  const [busy, setBusy] = useState(false);
  const [ready, setReady] = useState(false);
  const [synced, setSynced] = useState(false);
  const [now, setNow] = useState(() => Date.now());
  const [previewUntil, setPreviewUntil] = useState(0);
  const player = useAudioPlayer(require('../assets/offer-ping.wav'));
  const active = useRef(AppState.currentState === 'active');
  const [appActive, setAppActive] = useState(() => AppState.currentState === 'active');
  const online = useRef(false);
  const seen = useRef(new Set<string>());
  const receipts = useRef(new Set<string>());
  const lastGPS = useRef(0);
  const epoch = useRef(0);
  const polling = useRef(false);
  const needsOffline = useRef(true);
  const deliveryTracking = useRef(false);
  const backgroundDelivery = useRef<DeliverySession | null>(null);
  const deliveryOperation = useRef(false);
  const [backgroundTracking, setBackgroundTracking] = useState(false);
  const deliveryStopPending = useRef(false);
  const [sharingDelivery, setSharingDelivery] = useState(false);

  const ringing = Boolean(session && synced && !busy && appActive &&
    (previewUntil > now || (rider?.available && liveOffers(offers, now).length > 0)));

  useEffect(() => {
    let cancelled = false;
    // Expo AudioPlayer is a mutable native handle; loop is its documented setter.
    // eslint-disable-next-line react-hooks/immutability
    player.loop = ringing;
    if (ringing) {
      player.seekTo(0).then(() => {if (!cancelled) player.play();}).catch(() => {});
    } else player.pause();
    return () => {cancelled = true; player.pause();};
  }, [ringing, player]);

  useEffect(() => {
    setAudioModeAsync({playsInSilentMode: true, shouldPlayInBackground: false}).catch(() => {});
    SecureStore.getItemAsync(STORAGE).then(async raw => {
      if (raw) {
        const saved = JSON.parse(raw) as Session;
        if (saved.token?.length === 43 && serverURL(saved.server) === saved.server) {
          await SecureStore.setItemAsync(STORAGE, JSON.stringify(saved), keychain);
          setSession(saved); setServer(saved.server);
        }
      }
    }).catch(() => setMessage('Could not restore sign-in. Please connect again.')).finally(() => setReady(true));
    const tick = setInterval(() => setNow(Date.now()), 1000);
    return () => clearInterval(tick);
  }, []);

  const report = useCallback((error: unknown) => {
    setMessage(error instanceof APIError ? error.message : error instanceof Error && (error.message.startsWith('Location') || error.message.startsWith('Background')) ? error.message : 'Connection failed. Check your server address and connection.');
    if (error instanceof APIError && error.status === 401) {
      epoch.current++; online.current = false; deliveryTracking.current = false; setSharingDelivery(false);
      backgroundDelivery.current = null; setBackgroundTracking(false);
      void stopBackgroundDelivery().catch(() => {});
      setSession(null); setAccount(null); setRider(null); setOffers([]); setJobs([]);
      SecureStore.deleteItemAsync(STORAGE).catch(() => {});
    }
  }, []);

  async function updateGPS(s: Session, generation: number, shouldShare = () => true) {
    let timeout: ReturnType<typeof setTimeout> | undefined;
    try {
      if (deliveryStopPending.current) {
        await request(s, '/delivery-sharing', 'POST', {enabled: false});
        deliveryStopPending.current = false;
      }
      const position = await Promise.race([
        Location.getCurrentPositionAsync({accuracy: Location.Accuracy.High}),
        new Promise<never>((_, reject) => {timeout = setTimeout(() => reject(new Error('Location took too long. Move outdoors and try again.')), 15000);}),
      ]);
      if (generation !== epoch.current || !active.current || !shouldShare()) throw new Error('Location sharing paused. Keep the app open.');
      if (position.coords.accuracy == null || position.coords.accuracy > 200) throw new Error('Location is too approximate. Enable precise location and try again.');
      const config = backgroundDelivery.current;
      await request(s, config ? '/delivery-location' : '/location', 'POST', {latitude: position.coords.latitude, longitude: position.coords.longitude,
        ...(config ? {order_id: config.orderId, accuracy: position.coords.accuracy, timestamp: position.timestamp} : {})});
      lastGPS.current = Date.now();
    } finally {if (timeout) clearTimeout(timeout);}
  }

  async function goOffline(s: Session) {
    online.current = false;
    setRider(value => value ? {...value, available: false} : value);
    setOffers([]);
    await request(s, '/availability', 'POST', {available: false});
  }

  async function refresh(s: Session, generation: number) {
    if (polling.current || deliveryOperation.current || !active.current) return;
    polling.current = true;
    try {
      if (deliveryStopPending.current) {
        await request(s, '/delivery-sharing', 'POST', {enabled: false});
        deliveryStopPending.current = false;
      }
      if (needsOffline.current) {
        await goOffline(s);
        const restored = await restoreBackgroundDelivery(s);
        if (generation !== epoch.current || !active.current) return;
        backgroundDelivery.current = restored; setBackgroundTracking(Boolean(restored));
        deliveryTracking.current = Boolean(restored); setSharingDelivery(Boolean(restored));
        if (!restored) await request(s, '/delivery-sharing', 'POST', {enabled: false});
        deliveryStopPending.current = false;
        needsOffline.current = false;
        setSynced(true);
      }
      if ((online.current || deliveryTracking.current) && Date.now() - lastGPS.current > 25000) {
        try {await updateGPS(s, generation, () => online.current || deliveryTracking.current);}
        catch (error) {
          if (!backgroundDelivery.current) {deliveryTracking.current = false; setSharingDelivery(false); await request(s, '/delivery-sharing', 'POST', {enabled: false}).catch(() => {});}
          await goOffline(s).catch(() => {}); throw error;
        }
      }
      const me = await request<{rider: Rider; jobs: Job[]; matching?: MatchingStatus}>(s, '/me');
      const result = await request<{offers: Offer[]}>(s, '/offers');
      if (generation !== epoch.current || !active.current) return;
      setRider({...me.rider, available: online.current && me.rider.available});
      setJobs(me.jobs);
      setMatching(me.matching);
      if (deliveryTracking.current && (!me.jobs.some(job => job.status === 'out_for_delivery') || (backgroundDelivery.current && me.rider.delivery_tracking_enabled === false))) {
        deliveryTracking.current = false; setSharingDelivery(false);
        backgroundDelivery.current = null; setBackgroundTracking(false);
        await stopBackgroundDelivery();
        await request(s, '/delivery-sharing', 'POST', {enabled: false});
      }
      const pending = online.current ? liveOffers(result.offers) : [];
      setOffers(pending);
      void acknowledgeOffers(s, pending, receipts.current);
      if (unannouncedOffers(pending, seen.current).length) {
        Haptics.notificationAsync(Haptics.NotificationFeedbackType.Success).catch(() => {});
        setMessage('New shopping request nearby. Respond before the offer expires.');
      }
    } catch (error) {if (generation === epoch.current && active.current) report(error);}
    finally {polling.current = false;}
  }

  const refreshFromEffect = useEffectEvent(refresh);
  const pauseFromEffect = useEffectEvent(() => player.pause());
  const endSession = useEffectEvent(() => {epoch.current++; online.current = false; deliveryTracking.current = false;});
  const canWork = session?.kind !== 'account' || account?.rider_status === 'approved';

  useEffect(() => {
    if (!session || !canWork) return;
    const generation = ++epoch.current;
    seen.current.clear();
    receipts.current = new Set();
    needsOffline.current = true;
    const first = setTimeout(() => {setSynced(false); void refreshFromEffect(session, generation);}, 0);
    const timer = setInterval(() => void refreshFromEffect(session, generation), 3000);
    const listener = AppState.addEventListener('change', state => {
      active.current = state === 'active'; setAppActive(state === 'active');
      needsOffline.current = true;
      setSynced(false);
      if (!active.current) {
        pauseFromEffect(); setPreviewUntil(0);
        if (!backgroundDelivery.current) {
          if (deliveryTracking.current) request(session, '/delivery-sharing', 'POST', {enabled: false}).catch(() => {});
          deliveryTracking.current = false; setSharingDelivery(false);
        }
        setSynced(false);
        goOffline(session).catch(() => {});
        setMessage(backgroundDelivery.current ? 'Delivery tracking continues in the background. You are offline for new shopping offers.' : 'You are offline. Keep the app open and go available to receive offers.');
      } else {
        void refreshFromEffect(session, generation);
      }
    });
    return () => {clearTimeout(first); clearInterval(timer); listener.remove(); endSession();};
  }, [session, canWork]);

  const loadAccount = useCallback(async () => {
    if (!session || session.kind !== 'account') return;
    const generation = epoch.current;
    setAccountLoading(true);
    try {
      const result = await request<{account: AccountProfile}>(session, '/account');
      if (generation === epoch.current) setAccount(result.account);
    } catch (error) {if (generation === epoch.current) report(error);}
    finally {setAccountLoading(false);}
  }, [session, report]);

  useEffect(() => {
    if (session?.kind !== 'account') return;
    const first = setTimeout(() => void loadAccount(), 0);
    const timer = setInterval(() => {if (active.current) void loadAccount();}, 15000);
    return () => {clearTimeout(first); clearInterval(timer);};
  }, [session, loadAccount]);

  async function connect(saved: Session) {
    setBusy(true);
    try {
      try {await SecureStore.setItemAsync(STORAGE, JSON.stringify(saved), keychain);}
      catch (error) {await request(saved, saved.kind === 'account' ? '/account' : '/mobile/session', 'DELETE').catch(() => {}); throw error;}
      epoch.current++; setSynced(false); setAccount(null); setSession(saved); setServer(saved.server);
      setMessage('Signed in securely on this device.');
    } catch (error) {report(error); throw error;}
    finally {setBusy(false);}
  }

  async function apply() {
    if (!session) return;
    setBusy(true);
    try {
      const result = await request<{account: AccountProfile}>(session, '/account/application', 'POST', {});
      setAccount(result.account); setMessage('Application submitted. Check your approval status here.');
    } catch (error) {report(error);}
    finally {setBusy(false);}
  }

  async function jobAction(action: JobAction) {
    if (!session || deliveryOperation.current || busy) return false;
    const generation = epoch.current;
    setBusy(true); deliveryOperation.current = true;
    let ok = false;
    try {
      await request(session, action.path, 'POST', action.body);
      if (generation !== epoch.current) return false;
      if (action.body.status === 'delivered') {
        deliveryTracking.current = false; backgroundDelivery.current = null;
        setSharingDelivery(false); setBackgroundTracking(false);
        await stopBackgroundDelivery();
        await request(session, '/delivery-sharing', 'POST', {enabled: false});
      }
      setMessage('Job updated. Your customer can see the latest progress.'); ok = true;
    } catch (error) {report(error);}
    finally {
      deliveryOperation.current = false;
      await refresh(session, generation); setBusy(false);
    }
    return ok;
  }

  async function availability() {
    if (!session) return;
    setBusy(true);
    try {
      if (online.current) {await goOffline(session); setMessage('You are offline.');}
      else {
        const permission = await Location.requestForegroundPermissionsAsync();
        if (permission.status !== 'granted') throw new Error('Location permission is needed to match you with nearby shops.');
        const generation = epoch.current;
        await updateGPS(session, generation);
        await request(session, '/availability', 'POST', {available: true});
        if (generation !== epoch.current || !active.current) {await goOffline(session); return;}
        online.current = true;
        setRider(value => value ? {...value, available: true} : value);
        setMessage('Available for shopping requests within 5 km. Keep this app open.');
        await refresh(session, generation);
      }
    } catch (error) {report(error);}
    finally {setBusy(false);}
  }

  async function shareDeliveryLocation() {
    if (!session) return;
    setBusy(true); deliveryOperation.current = true;
    try {
      if (deliveryTracking.current) {
        deliveryTracking.current = false; deliveryStopPending.current = true; setSharingDelivery(false);
        backgroundDelivery.current = null; setBackgroundTracking(false);
        try {await stopBackgroundDelivery();}
        finally {await request(session, '/delivery-sharing', 'POST', {enabled: false});}
        deliveryStopPending.current = false;
        setMessage('Delivery location sharing stopped.');
        return;
      }
      if (await backgroundDeliveryAvailable()) {
        const job = jobs.find(job => job.status === 'out_for_delivery');
        if (!job) throw new Error('Location tracking needs an active delivery.');
        const config = await startBackgroundDelivery(session, job.id);
        backgroundDelivery.current = config; setBackgroundTracking(true);
        deliveryTracking.current = true; setSharingDelivery(true);
        setMessage('Live delivery tracking enabled. Location updates continue when you switch apps or lock the phone.');
        return;
      }
      const permission = await Location.requestForegroundPermissionsAsync();
      if (permission.status !== 'granted') throw new Error('Location permission is needed for delivery arrival updates.');
      const generation = epoch.current;
      await updateGPS(session, generation);
      if (generation !== epoch.current || !active.current) return;
      await request(session, '/delivery-sharing', 'POST', {enabled: true});
      if (generation !== epoch.current || !active.current) {
        await request(session, '/delivery-sharing', 'POST', {enabled: false}); return;
      }
      deliveryTracking.current = true; setSharingDelivery(true);
      setMessage('Sharing delivery location. Keep this app open so the customer receives arrival updates.');
    } catch (error) {report(error);}
    finally {deliveryOperation.current = false; setBusy(false);}
  }

  async function reply(offer: Offer, action: 'accept' | 'decline') {
    if (!session) return false;
    player.pause(); setPreviewUntil(0);
    setBusy(true);
    try {
      await request(session, `/offers/${offer.id}`, 'POST', {action});
      setOffers(value => value.filter(item => item.id !== offer.id));
      setMessage(action === 'accept' ? 'Shopping job accepted. Your shopping list is ready in My jobs.' : 'Offer declined. Waiting for the next request.');
      return true;
    } catch (error) {report(error); return false;}
    finally {await refresh(session, epoch.current); setBusy(false);}
  }

  async function logout() {
    if (!session) return;
    setBusy(true); deliveryOperation.current = true; online.current = false; needsOffline.current = true;
    try {
      deliveryTracking.current = false; backgroundDelivery.current = null; setSharingDelivery(false); setBackgroundTracking(false);
      try {await stopBackgroundDelivery();}
      finally {await request(session, session.kind === 'account' ? '/account' : '/mobile/session', 'DELETE');}
      await SecureStore.deleteItemAsync(STORAGE);
      epoch.current++; online.current = false; deliveryTracking.current = false; setSharingDelivery(false);
      setSession(null); setAccount(null); setRider(null); setOffers([]); setJobs([]); setMessage('Signed out.');
    } catch (error) {report(error);}
    finally {deliveryOperation.current = false; setBusy(false);}
  }

  const testAlert = () => {setPreviewUntil(Date.now() + 6000); Haptics.notificationAsync(Haptics.NotificationFeedbackType.Success).catch(() => {});};
  return {server, setServer, session, account, accountLoading, rider, jobs, offers, matching, busy, ready, synced, now, message, report, connect, apply, loadAccount, availability, reply, logout, jobAction, shareDeliveryLocation, sharingDelivery, backgroundTracking, testAlert, refresh: () => session ? refresh(session, epoch.current) : Promise.resolve()};
}
