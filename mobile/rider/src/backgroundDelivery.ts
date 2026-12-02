import * as TaskManager from 'expo-task-manager';
import * as Location from 'expo-location';
import * as SecureStore from 'expo-secure-store';
import {request, serverURL} from './api';
import type {Job, Rider, Session} from './api';
import {sendDeliveryFix, latestDeliveryFix} from './deliveryLocation';
import type {DeliverySession} from './deliveryLocation';
import {SESSION_STORAGE} from './session';

const TASK = 'shopping-agent-active-delivery-location';
const STORAGE = 'shopping-agent-active-delivery';
const keychain = {keychainAccessible: SecureStore.AFTER_FIRST_UNLOCK_THIS_DEVICE_ONLY};
const options: Location.LocationTaskOptions = {
  accuracy: Location.Accuracy.High, timeInterval: 15000, distanceInterval: 0,
  deferredUpdatesInterval: 10000, pausesUpdatesAutomatically: false,
  showsBackgroundLocationIndicator: true, activityType: Location.ActivityType.AutomotiveNavigation,
  foregroundService: {notificationTitle: 'Delivery location sharing is on',
    notificationBody: 'Sharing location with your active delivery customer.', killServiceOnDestroy: true},
};

async function readConfig(): Promise<DeliverySession | null> {
  const raw = await SecureStore.getItemAsync(STORAGE);
  if (!raw) return null;
  try {
    const config = JSON.parse(raw) as DeliverySession;
    if (config.token?.length !== 43 || typeof config.trackingId !== 'string' || serverURL(config.server) !== config.server || !/^[0-9a-f-]{36}$/i.test(config.orderId)) return null;
    return config;
  } catch {return null;}
}

async function allowed(config: DeliverySession) {
  const current = await readConfig();
  const raw = await SecureStore.getItemAsync(SESSION_STORAGE);
  let session: Session | null;
  try {session = raw ? JSON.parse(raw) as Session : null;} catch {return false;}
  return current?.token === config.token && current.server === config.server && current.orderId === config.orderId && current.trackingId === config.trackingId &&
    session?.token === config.token && session.server === config.server;
}

export async function stopBackgroundDelivery(expected?: DeliverySession) {
  if (expected) {
    const current = await readConfig();
    if (current && current.trackingId !== expected.trackingId) return;
  }
  // Remove consent before stopping the OS task; an in-flight task rechecks it.
  let failure: unknown;
  try {await SecureStore.deleteItemAsync(STORAGE);} catch (error) {failure = error;}
  try {if (await Location.hasStartedLocationUpdatesAsync(TASK)) await Location.stopLocationUpdatesAsync(TASK);}
  catch (error) {failure ||= error;}
  if (failure) throw failure;
}

TaskManager.defineTask<{locations: Location.LocationObject[]}>(TASK, async ({data,error}) => {
  if (error || !data?.locations) return;
  try {
    const config = await readConfig();
    if (!config) {await stopBackgroundDelivery(); return;}
    const result = await sendDeliveryFix(config, data.locations, () => allowed(config));
    if (result === 'stop') await stopBackgroundDelivery(config);
  } catch {
    // Transient network/keychain failures wait for the next OS fix. No coordinates are logged or queued.
  }
});

export const backgroundDeliveryAvailable = () => TaskManager.isAvailableAsync();

export async function startBackgroundDelivery(session: Session, orderId: string) {
  if (!await TaskManager.isAvailableAsync()) throw new Error('Background tracking needs the development build, not Expo Go.');
  const foreground = await Location.requestForegroundPermissionsAsync();
  if (foreground.status !== 'granted') throw new Error('Location permission is needed for live delivery tracking.');
  const background = await Location.requestBackgroundPermissionsAsync();
  if (background.status !== 'granted') throw new Error('Location background access is needed to update delivery while the phone is locked.');
  const me = await request<{jobs: Job[]}>(session, '/me');
  if (!me.jobs.some(job => job.id === orderId && job.status === 'out_for_delivery')) throw new Error('Location tracking needs an active delivery.');
  const config = {...session, orderId, trackingId: `${Date.now()}-${Math.random()}`};
  await request(session, '/delivery-sharing', 'POST', {enabled: true});
  try {
    await SecureStore.setItemAsync(STORAGE, JSON.stringify(config), keychain);
    let timer: ReturnType<typeof setTimeout> | undefined;
    let position: Location.LocationObject;
    try {
      position = await Promise.race([
        Location.getCurrentPositionAsync({accuracy: Location.Accuracy.High}),
        new Promise<never>((_, reject) => {timer = setTimeout(() => reject(new Error('Location took too long. Move outdoors and try again.')), 15000);}),
      ]);
    } finally {if (timer) clearTimeout(timer);}

    const fix = latestDeliveryFix([position]);
    if (!fix) throw new Error('Location is too approximate or old. Enable precise location and try again.');
    await request(session, '/delivery-location', 'POST', {order_id: orderId, latitude: fix.coords.latitude,
      longitude: fix.coords.longitude, accuracy: fix.coords.accuracy, timestamp: fix.timestamp});
    await Location.startLocationUpdatesAsync(TASK, options);
    return config;
  } catch (error) {
    await stopBackgroundDelivery(config).catch(() => {});
    await request(session, '/delivery-sharing', 'POST', {enabled: false}).catch(() => {});
    throw error;
  }
}

export async function restoreBackgroundDelivery(session: Session) {
  const config = await readConfig();
  if (!config) return null;
  if (!await allowed(config) || config.token !== session.token || config.server !== session.server) {
    await stopBackgroundDelivery(); return null;
  }
  const me = await request<{jobs: Job[]; rider: Rider}>(session, '/me');
  const permission = await Location.getBackgroundPermissionsAsync();
  if (!me.rider.delivery_tracking_enabled || !me.jobs.some(job => job.id === config.orderId && job.status === 'out_for_delivery') || permission.status !== 'granted') {
    await stopBackgroundDelivery();
    await request(session, '/delivery-sharing', 'POST', {enabled: false}).catch(() => {});
    return null;
  }
  if (!await Location.hasStartedLocationUpdatesAsync(TASK)) await Location.startLocationUpdatesAsync(TASK, options);
  return config;
}
