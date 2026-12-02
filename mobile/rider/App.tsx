import {useEffect, useRef, useState} from 'react';
import {AppState, Linking, Pressable, ScrollView, StyleSheet, Text, TextInput, View} from 'react-native';
import {SafeAreaProvider, SafeAreaView} from 'react-native-safe-area-context';
import {StatusBar} from 'expo-status-bar';
import * as SecureStore from 'expo-secure-store';
import * as Location from 'expo-location';
import * as Haptics from 'expo-haptics';
import {setAudioModeAsync, useAudioPlayer} from 'expo-audio';
import {APIError, acknowledgeOffers, matchingMessage, liveOffers, request, serverURL, unannouncedOffers} from './src/api';
import type {Job, Offer, Rider, Session, MatchingStatus} from './src/api';
import {SESSION_STORAGE} from './src/session';
import {backgroundDeliveryAvailable, restoreBackgroundDelivery, startBackgroundDelivery, stopBackgroundDelivery} from './src/backgroundDelivery';
import type {DeliverySession} from './src/deliveryLocation';

const STORAGE = SESSION_STORAGE;
const keychain = {keychainAccessible: SecureStore.AFTER_FIRST_UNLOCK_THIS_DEVICE_ONLY};
const DEFAULT_SERVER = process.env.EXPO_PUBLIC_API_URL || 'https://deal-agent-beta.onrender.com';

export default function App() {
  const [server, setServer] = useState(DEFAULT_SERVER);
  const [code, setCode] = useState('');
  const [session, setSession] = useState<Session | null>(null);
  const [rider, setRider] = useState<Rider | null>(null);
  const [offers, setOffers] = useState<Offer[]>([]);
  const [matching, setMatching] = useState<MatchingStatus | undefined>();
  const [jobs, setJobs] = useState<Job[]>([]);
  const [message, setMessage] = useState('Sign in on the website, apply as a rider, then connect this app after approval.');
  const [busy, setBusy] = useState(false);
  const [ready, setReady] = useState(false);
  const [synced, setSynced] = useState(false);
  const [now, setNow] = useState(Date.now());
  const [previewUntil, setPreviewUntil] = useState(0);
  const player = useAudioPlayer(require('./assets/offer-ping.wav'));
  const active = useRef(AppState.currentState === 'active');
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

  const ringing = Boolean(session && synced && !busy && active.current &&
    (previewUntil > now || (rider?.available && liveOffers(offers, now).length > 0)));

  useEffect(() => {
    let cancelled = false;
    player.loop = ringing;
    if (ringing) {
      player.seekTo(0).then(() => {if (!cancelled) player.play();}).catch(() => {});
    } else player.pause();
    return () => {cancelled = true; player.pause(); player.loop = false;};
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

  function report(error: unknown) {
    setMessage(error instanceof APIError ? error.message : error instanceof Error && (error.message.startsWith('Location') || error.message.startsWith('Background')) ? error.message : 'Connection failed. Check your server address and connection.');
    if (error instanceof APIError && error.status === 401) {
      epoch.current++; online.current = false; deliveryTracking.current = false; setSharingDelivery(false);
      backgroundDelivery.current = null; setBackgroundTracking(false);
      void stopBackgroundDelivery().catch(() => {});
      setSession(null); setRider(null); setOffers([]); setJobs([]);
      SecureStore.deleteItemAsync(STORAGE).catch(() => {});
    }
  }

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

  useEffect(() => {
    if (!session) return;
    const generation = ++epoch.current;
    seen.current.clear();
    receipts.current = new Set();
    needsOffline.current = true;
    setSynced(false);
    refresh(session, generation);
    const timer = setInterval(() => refresh(session, generation), 3000);
    const listener = AppState.addEventListener('change', state => {
      active.current = state === 'active';
      needsOffline.current = true;
      setSynced(false);
      if (!active.current) {
        player.pause(); setPreviewUntil(0);
        if (!backgroundDelivery.current) {
          if (deliveryTracking.current) request(session, '/delivery-sharing', 'POST', {enabled: false}).catch(() => {});
          deliveryTracking.current = false; setSharingDelivery(false);
        }
        setSynced(false);
        goOffline(session).catch(() => {});
        setMessage(backgroundDelivery.current ? 'Delivery tracking continues in the background. You are offline for new shopping offers.' : 'You are offline. Keep the app open and go available to receive offers.');
      } else {
        refresh(session, generation);
      }
    });
    return () => {clearInterval(timer); listener.remove(); epoch.current++; online.current = false; deliveryTracking.current = false;};
  }, [session]);

  async function connect() {
    setBusy(true);
    try {
      const origin = serverURL(server);
      const result = await request<{token: string; rider: Rider}>({server: origin, token: ''}, '/mobile/session', 'POST', {code: code.trim()});
      const saved = {server: origin, token: result.token};
      try {await SecureStore.setItemAsync(STORAGE, JSON.stringify(saved), keychain);}
      catch (error) {await request(saved, '/mobile/session', 'DELETE').catch(() => {}); throw error;}
      setSession(saved); setRider(result.rider); setCode('');
      setMessage('Connected. Go available when you are ready to shop.');
    } catch (error) {report(error);}
    finally {setBusy(false);}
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
    if (!session) return;
    player.pause(); setPreviewUntil(0);
    setBusy(true);
    try {
      await request(session, `/offers/${offer.id}`, 'POST', {action});
      setOffers(value => value.filter(item => item.id !== offer.id));
      setMessage(action === 'accept' ? 'Shopping job accepted. Open your rider dashboard for the shopping list and delivery details.' : 'Offer declined. Waiting for the next request.');
    } catch (error) {report(error);}
    finally {await refresh(session, epoch.current); setBusy(false);}
  }

  async function logout() {
    if (!session) return;
    setBusy(true); deliveryOperation.current = true; online.current = false; needsOffline.current = true;
    try {
      deliveryTracking.current = false; backgroundDelivery.current = null; setSharingDelivery(false); setBackgroundTracking(false);
      try {await stopBackgroundDelivery();}
      finally {await request(session, '/mobile/session', 'DELETE');}
      await SecureStore.deleteItemAsync(STORAGE);
      epoch.current++; online.current = false; deliveryTracking.current = false; setSharingDelivery(false);
      setSession(null); setRider(null); setOffers([]); setJobs([]); setMessage('Signed out.');
    } catch (error) {report(error);}
    finally {deliveryOperation.current = false; setBusy(false);}
  }

  function open(path: string) {
    try {Linking.openURL(`${serverURL(session?.server || server)}${path}`).catch(report);}
    catch (error) {report(error);}
  }
  const button = (label: string, action: () => void, secondary = false, disabled = busy) => <Pressable accessibilityRole="button" disabled={disabled} onPress={action} style={[styles.button, secondary && styles.secondary, disabled && {opacity: 0.5}]}><Text style={[styles.buttonText, secondary && {color: '#153043'}]}>{label}</Text></Pressable>;

  return <SafeAreaProvider><SafeAreaView style={styles.safe}><StatusBar style="dark" /><ScrollView contentContainerStyle={styles.page} keyboardShouldPersistTaps="handled">
    <Text style={styles.eyebrow}>SHOPPING AGENT · RIDER</Text>
    <Text style={styles.title}>{session ? `Hello, ${rider?.name || 'rider'}` : 'Ready to shop?'}</Text>
    <Text style={styles.body}>Your first rider test · Keep the app open to receive shopping offers.</Text>
    <View accessibilityLiveRegion="polite" style={styles.notice}><Text>{message}</Text></View>
    {!session ? <>
      <Text style={styles.label}>Server address</Text>
      <TextInput accessibilityLabel="Server address" value={server} onChangeText={setServer} autoCapitalize="none" autoCorrect={false} keyboardType="url" style={styles.input} />
      {button('Sign up / rider application', () => open('/rider/register'), true, !ready || busy)}
      {button('Get an app sign-in code', () => open('/rider/mobile'), true, !ready || busy)}
      <Text style={styles.label}>One-time app sign-in code</Text>
      <TextInput accessibilityLabel="App sign-in code" value={code} onChangeText={setCode} autoCapitalize="none" autoCorrect={false} secureTextEntry style={styles.input} />
      {button('Connect rider app', connect, false, !ready || busy || code.trim().length !== 43)}
    </> : <>
      <View style={styles.status}><Text style={styles.heading}>{rider?.available ? '● Available' : '○ Offline'}</Text><Text style={styles.body}>Location is shared while available, or while delivery sharing is enabled. Keep the app open.</Text></View>
      {button(rider?.available ? 'Go offline' : 'Go available', availability, false, busy || !rider || !synced)}
      {liveOffers(offers, now).map(offer => <View key={offer.id} style={styles.offer} accessibilityLiveRegion="assertive">
        <Text style={styles.eyebrow}>NEW SHOPPING REQUEST</Text>
        <Text style={styles.heading}>{offer.pickup.name}</Text>
        <Text style={styles.body}>{offer.pickup.store} · Within 5 km</Text>
        <Text style={styles.countdown}>{Math.max(0, Math.ceil((Date.parse(offer.expires_at) - now) / 1000))} seconds to respond</Text>
        {button('Accept shopping offer', () => reply(offer, 'accept'))}
        {button('Decline', () => reply(offer, 'decline'), true)}
      </View>)}
      {jobs.map(job => <View key={job.id} style={styles.status}><Text style={styles.heading}>Current job · {job.store}</Text><Text>{job.status.replaceAll('_', ' ')} · {job.id.slice(0, 8)}</Text></View>)}
      {jobs.length === 0 && offers.length === 0 && <Text style={styles.body}>{rider?.available ? matchingMessage(matching) : 'Go available near a configured pickup branch to start receiving offers.'}</Text>}
      {jobs.some(job => job.status === 'out_for_delivery') && <>
        <Text style={styles.body}>{backgroundTracking ? 'Live delivery tracking is on, including while the phone is locked. It stops when the delivery ends or you turn sharing off.' : 'Enable live delivery tracking so your customer receives arrival updates. Allow background location when prompted. Expo Go requires this app to remain open.'}</Text>
        {button(sharingDelivery ? 'Stop sharing delivery location' : 'Enable live delivery tracking', shareDeliveryLocation)}
      </>}
      {button('Open rider dashboard', () => open('/rider/dashboard'), true)}
      {button('Test alert sound', () => {setPreviewUntil(Date.now() + 6000); Haptics.notificationAsync(Haptics.NotificationFeedbackType.Success).catch(() => {});}, true)}
      {button('Logout', logout, true)}
    </>}
    <Text style={styles.footer}>First checkpoint: alerts while the app is open. Background notifications and payments are not enabled.</Text>
  </ScrollView></SafeAreaView></SafeAreaProvider>;
}

const styles = StyleSheet.create({
  safe: {flex: 1, backgroundColor: '#f4f7f6'}, page: {padding: 24, gap: 14, paddingBottom: 48, width: '100%', maxWidth: 600, alignSelf: 'center'},
  eyebrow: {color: '#176c56', fontSize: 12, fontWeight: '800', letterSpacing: 1.4}, title: {color: '#153043', fontSize: 32, fontWeight: '800'}, body: {color: '#526371', fontSize: 15, lineHeight: 22},
  notice: {padding: 16, backgroundColor: '#e2eee9', borderRadius: 12}, label: {color: '#153043', fontWeight: '700'}, input: {backgroundColor: 'white', borderWidth: 1, borderColor: '#b6c8c0', borderRadius: 10, padding: 14, fontSize: 16},
  button: {padding: 16, borderRadius: 12, backgroundColor: '#176c56', alignItems: 'center'}, secondary: {backgroundColor: '#e2e8eb'}, buttonText: {color: 'white', fontSize: 16, fontWeight: '700'},
  status: {padding: 18, borderRadius: 14, backgroundColor: 'white', gap: 8}, heading: {fontSize: 21, fontWeight: '700', color: '#153043'}, offer: {padding: 20, borderRadius: 16, backgroundColor: '#fff4dc', borderWidth: 2, borderColor: '#d99a24', gap: 14},
  countdown: {color: '#855b00', fontWeight: '700'}, footer: {marginTop: 12, fontSize: 12, lineHeight: 18, color: '#667780'},
});
