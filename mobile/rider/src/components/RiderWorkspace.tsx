import {useCallback, useState} from 'react';
import {Pressable, RefreshControl, ScrollView, StyleSheet, Text, View} from 'react-native';
import type {Job, MatchingStatus, Offer, Rider, Session} from '../api';
import {liveOffers, matchingMessage, request} from '../api';
import {Action, Badge, currency, Empty, palette, statusLabel, ui} from './ui';
import {JobDetail} from './JobDetail';
import type {JobAction} from './JobDetail';

type Tab = 'Overview' | 'My jobs' | 'History' | 'Account';
export function RiderWorkspace({session, rider, jobs, offers, matching, busy, synced, now, onAvailability, onReply, onRefresh, onAction, onLogout, onTestAlert, onShare, sharing, backgroundTracking, report}: {
  session: Session; rider: Rider | null; jobs: Job[]; offers: Offer[]; matching?: MatchingStatus;
  busy: boolean; synced: boolean; now: number; onAvailability: () => void;
  onReply: (offer: Offer, action: 'accept' | 'decline') => Promise<boolean>; onRefresh: () => Promise<void>;
  onAction: (action: JobAction) => Promise<boolean>; onLogout: () => void; onTestAlert: () => void;
  onShare: () => void; sharing: boolean; backgroundTracking: boolean; report: (error: unknown) => void;
}) {
  const [tab, setTab] = useState<Tab>('Overview');
  const [selected, setSelected] = useState<string | null>(null);
  const [history, setHistory] = useState<Job[]>([]);
  const [loading, setLoading] = useState(false);
  const [historyError, setHistoryError] = useState(false);
  const [refreshing, setRefreshing] = useState(false);
  const pending = liveOffers(offers, now);
  const currentJob = [...jobs, ...history].find(job => job.id === selected);
  const loadHistory = useCallback(async () => {
    setLoading(true); setHistoryError(false);
    try {const result = await request<{jobs: Job[]}>(session, '/jobs?scope=history'); setHistory(result.jobs);}
    catch (error) {setHistoryError(true); report(error);}
    finally {setLoading(false);}
  }, [session, report]);
  function chooseTab(name: Tab) {
    setSelected(null); setTab(name);
    if (name === 'History') void loadHistory();
  }
  async function refresh() {
    setRefreshing(true);
    try {if (tab === 'History') await loadHistory(); else await onRefresh();}
    finally {setRefreshing(false);}
  }
  async function act(action: JobAction) {
    const ok = await onAction(action);
    if (ok && action.body.status === 'delivered') {setSelected(null); setTab('History'); void loadHistory();}
    return ok;
  }
  const openJob = (id: string) => {setSelected(id); setTab('My jobs');};
  return <View style={styles.workspace}>
    <View style={styles.header}><View><Text style={styles.brand}>shopping<Text style={styles.brandLight}>agent</Text></Text><Text style={styles.headerLabel}>RIDER WORKSPACE</Text></View><Badge>{rider?.available ? 'Available' : 'Offline'}</Badge></View>
    <ScrollView keyboardShouldPersistTaps="handled" contentContainerStyle={ui.page} refreshControl={<RefreshControl refreshing={refreshing} onRefresh={refresh} tintColor={palette.brand} />}>
      {selected && currentJob ? <><Action label="Back to jobs" secondary onPress={() => setSelected(null)} /><JobDetail key={currentJob.id} job={currentJob} busy={busy || !synced} onAction={act} sharing={sharing} backgroundTracking={backgroundTracking} onShare={onShare} /></> : <>
        <View style={ui.stack}><Text style={ui.eyebrow}>{tab === 'Overview' ? 'YOUR WORKDAY' : 'RIDER WORKSPACE'}</Text><Text accessibilityRole="header" style={ui.title}>{tab === 'Overview' ? `Hello, ${rider?.name || 'rider'}` : tab}</Text><Text style={ui.body}>{tab === 'Overview' ? 'Everything you need for the next pickup.' : tab === 'My jobs' ? 'From store pickup to the customer’s door.' : tab === 'History' ? 'Your most recent completed and cancelled jobs.' : 'Manage your availability and app preferences.'}</Text></View>
        {tab === 'Overview' && <>
          <View style={ui.card}><View style={ui.row}><Text style={ui.heading}>{rider?.available ? 'Ready for requests' : 'You’re offline'}</Text><Badge>{synced ? 'Connected' : 'Connecting…'}</Badge></View><Text style={ui.body}>{rider?.available ? 'Keep the app open. We’ll alert you when a shopping request arrives nearby.' : 'Go available when you are ready to receive shopping requests near you.'}</Text><Action label={rider?.available ? 'Go offline' : 'Go available'} onPress={onAvailability} disabled={busy || !rider || !synced} /></View>
          {pending.map(offer => <View key={offer.id} accessibilityLiveRegion="assertive" style={[ui.card, styles.offer]}>
            <View style={ui.row}><Text style={ui.eyebrow}>NEW SHOPPING REQUEST</Text><Badge warning>{Math.max(0, Math.ceil((Date.parse(offer.expires_at) - now) / 1000))}s remaining</Badge></View>
            <Text style={ui.heading}>{offer.pickup.name}</Text><Text style={ui.body}>Pickup within 5 km · {offer.pickup.store}</Text>
            <Action label="Accept shopping offer" disabled={busy || !synced} onPress={async () => {if (await onReply(offer, 'accept')) setTab('My jobs');}} /><Action label="Decline" secondary disabled={busy || !synced} onPress={() => void onReply(offer, 'decline')} />
          </View>)}
          <View style={ui.row}><Text accessibilityRole="header" style={ui.heading}>Active jobs</Text><Text style={ui.small}>{jobs.length} in progress</Text></View>
          {jobs.map(job => <JobRow key={job.id} job={job} onPress={() => openJob(job.id)} />)}
          {!jobs.length && !pending.length && <Empty title={rider?.available ? 'Waiting for your next request' : 'Your next job will appear here'}>{rider?.available ? matchingMessage(matching) : 'Once you accept a request, your shopping list and delivery details stay right here in the app.'}</Empty>}
        </>}
        {tab === 'My jobs' && <>{jobs.map(job => <JobRow key={job.id} job={job} onPress={() => openJob(job.id)} />)}{!jobs.length && <Empty title="No active jobs">Accepted requests appear here. Go to Overview to manage your availability.</Empty>}</>}
        {tab === 'History' && <>
          {loading ? <View accessibilityLabel="Loading delivery history" accessibilityState={{busy: true}} style={ui.card}><Text style={ui.body}>Loading your deliveries…</Text></View> : historyError ? <View style={ui.card}><Text style={ui.body}>Delivery history could not be loaded.</Text><Action label="Try again" secondary onPress={() => void loadHistory()} /></View> : history.length ? history.map(job => <JobRow key={job.id} job={job} onPress={() => setSelected(job.id)} />) : <Empty title="No completed deliveries yet">Your delivered and cancelled jobs will be saved here.</Empty>}
        </>}
        {tab === 'Account' && <>
          <View style={ui.card}><Text style={ui.eyebrow}>APPROVED RIDER</Text><Text style={ui.heading}>{rider?.name || 'Your account'}</Text><Text style={ui.body}>You are signed in on this device. Your account and all delivery activities are available in this app.</Text></View>
          <View style={ui.card}><Text accessibilityRole="header" style={ui.heading}>Location & alerts</Text><Text style={ui.body}>Location is shared while available for offers or when you enable delivery tracking. Leaving the app pauses new offers; enabled background delivery tracking continues during a delivery.</Text><Action label="Test alert sound" secondary onPress={onTestAlert} disabled={busy} />{sharing && <Action label="Stop sharing delivery location" secondary onPress={onShare} disabled={busy} />}</View>
          <Action label="Sign out" destructive onPress={onLogout} disabled={busy} />
        </>}
      </>}
    </ScrollView>
    <View style={styles.navigation} accessibilityRole="tablist">{(['Overview', 'My jobs', 'History', 'Account'] as Tab[]).map(name => <Pressable key={name} accessibilityRole="tab" accessibilityState={{selected: tab === name}} onPress={() => chooseTab(name)} style={[styles.tab, tab === name && styles.activeTab]}><Text style={[styles.tabLabel, tab === name && styles.activeLabel]}>{name}</Text></Pressable>)}</View>
  </View>;
}
function JobRow({job, onPress}: {job: Job; onPress: () => void}) {
  return <Pressable accessibilityRole="button" accessibilityLabel={`View ${job.store} order ${job.id.slice(0, 8)}, ${statusLabel(job.status)}`} onPress={onPress} style={({pressed}) => [ui.card, pressed && styles.pressed]}>
    <View style={ui.row}><Text style={ui.eyebrow}>{job.store.toUpperCase()}</Text><Badge>{statusLabel(job.status)}</Badge></View><Text style={ui.heading}>{job.pickup_branch_name || 'Supermarket pickup'}</Text><Text style={ui.body} numberOfLines={2}>{job.address || 'View shopping and delivery details'}</Text><View style={ui.row}><Text style={ui.small}>#{job.id.slice(0, 8).toUpperCase()} · {job.items?.length || 0} items</Text><Text style={ui.label}>{currency(job.actual_total || job.subtotal || job.estimated_total)} →</Text></View>
  </Pressable>;
}
const styles = StyleSheet.create({
  workspace: {flex: 1}, header: {paddingVertical: 16, paddingHorizontal: 20, backgroundColor: palette.ink, flexDirection: 'row', justifyContent: 'space-between', alignItems: 'center', gap: 12},
  brand: {fontSize: 23, fontWeight: '700', color: palette.surface, letterSpacing: -0.5}, brandLight: {fontWeight: '400'}, headerLabel: {fontSize: 10, letterSpacing: 1.5, color: '#cedbd5', marginTop: 4},
  offer: {borderColor: '#bc8a26', backgroundColor: palette.warningSoft}, navigation: {flexDirection: 'row', backgroundColor: palette.surface, borderTopWidth: 1, borderTopColor: palette.line},
  tab: {flex: 1, minHeight: 56, justifyContent: 'center', alignItems: 'center', borderTopWidth: 3, borderTopColor: 'transparent'}, activeTab: {borderTopColor: palette.brand},
  tabLabel: {fontSize: 12, lineHeight: 18, color: palette.muted, textAlign: 'center'}, activeLabel: {color: palette.brand, fontWeight: '700'}, pressed: {opacity: 0.7},
});
