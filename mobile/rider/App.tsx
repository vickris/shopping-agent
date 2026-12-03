import {StyleSheet, Text, View} from 'react-native';
import {SafeAreaProvider, SafeAreaView} from 'react-native-safe-area-context';
import {StatusBar} from 'expo-status-bar';
import {AccessScreen, ApplicationScreen} from './src/components/AccessScreen';
import {RiderWorkspace} from './src/components/RiderWorkspace';
import {Action, palette, ui} from './src/components/ui';
import {useRiderSession} from './src/useRiderSession';

export default function App() {
  const {server, setServer, session, account, accountLoading, rider, jobs, offers, matching, busy, ready, synced, now, message, report, connect, apply, loadAccount, availability, reply, logout, jobAction, shareDeliveryLocation, sharingDelivery, backgroundTracking, testAlert, refresh} = useRiderSession();
  return <SafeAreaProvider><SafeAreaView style={styles.safe}><StatusBar style="auto" />
    {message ? <View accessibilityLiveRegion="polite" style={styles.message}><Text style={ui.small}>{message}</Text></View> : null}
    {!session ? <AccessScreen server={server} onServer={setServer} onConnect={connect} busy={busy} ready={ready} report={report} />
      : session.kind === 'account' && !account ? <View style={ui.page}><Text accessibilityRole="header" style={ui.title}>Your rider account</Text><Text style={ui.body}>{accountLoading ? 'Loading your account…' : 'Could not load your account. Check your connection and try again.'}</Text><Action label="Try again" disabled={accountLoading} onPress={() => void loadAccount()} secondary /><Action label="Sign out" disabled={busy} onPress={logout} secondary /></View>
      : session.kind === 'account' && account && account.rider_status !== 'approved' ? <ApplicationScreen account={account} busy={busy || accountLoading} onApply={apply} onRefresh={() => void loadAccount()} onLogout={logout} />
      : <RiderWorkspace session={session} rider={rider} jobs={jobs} offers={offers} matching={matching} busy={busy} synced={synced} now={now}
        onAvailability={availability} onReply={reply} onRefresh={refresh} onAction={jobAction} onLogout={logout}
        onTestAlert={testAlert}
        onShare={shareDeliveryLocation} sharing={sharingDelivery} backgroundTracking={backgroundTracking} report={report} />}
  </SafeAreaView></SafeAreaProvider>;
}
const styles = StyleSheet.create({
  safe: {flex: 1, backgroundColor: palette.background},
  message: {paddingHorizontal: 20, paddingVertical: 8, borderBottomWidth: 1, borderBottomColor: palette.line, backgroundColor: palette.brandSoft},
});
