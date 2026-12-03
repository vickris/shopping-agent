import {useState} from 'react';
import {ScrollView, Text, TextInput, View} from 'react-native';
import {request, serverURL} from '../api';
import type {AccountProfile, Session} from '../api';
import {Action, ui} from './ui';

export function AccessScreen({server, onServer, onConnect, busy, ready, report}: {
  server: string; onServer: (value: string) => void;
  onConnect: (session: Session) => Promise<void>; busy: boolean; ready: boolean; report: (error: unknown) => void;
}) {
  const [phone, setPhone] = useState('');
  const [otp, setOTP] = useState('');
  const [challenge, setChallenge] = useState('');
  const [appCode, setAppCode] = useState('');
  const [advanced, setAdvanced] = useState(false);
  const [pending, setPending] = useState(false);
  const [notice, setNotice] = useState('');
  const disabled = busy || pending || !ready;
  async function submit() {
    setPending(true);
    try {
      const origin = serverURL(server);
      if (!challenge) {
        const result = await request<{challenge: string}>({server: origin, token: ''}, '/account/code', 'POST', {phone});
        setChallenge(result.challenge); setNotice('Code sent. Enter the six-digit code within five minutes.');
      } else {
        const result = await request<{token: string; account: AccountProfile}>({server: origin, token: ''}, '/account/verify', 'POST', {challenge, code: otp});
        await onConnect({server: origin, token: result.token, kind: 'account'});
      }
    } catch (error) {report(error);}
    finally {setPending(false);}
  }
  async function connectCode() {
    setPending(true);
    try {
      const origin = serverURL(server);
      const result = await request<{token: string}>({server: origin, token: ''}, '/mobile/session', 'POST', {code: appCode.trim()});
      await onConnect({server: origin, token: result.token, kind: 'rider'});
    } catch (error) {report(error);}
    finally {setPending(false);}
  }
  return <ScrollView keyboardShouldPersistTaps="handled" contentContainerStyle={ui.page}>
    <View style={ui.stack}><Text style={ui.eyebrow}>SHOPPING AGENT / RIDER</Text><Text accessibilityRole="header" style={ui.title}>Your next delivery{ '\n'}starts here.</Text><Text style={ui.body}>Sign in, receive shopping requests, and manage every delivery in one place.</Text></View>
    <View style={ui.card}>
      <Text accessibilityRole="header" style={ui.heading}>{challenge ? 'Check your phone' : 'Sign in or join the team'}</Text>
      <Text style={ui.body}>{challenge ? `We sent a verification code to ${phone}.` : 'Use your verified phone number. New riders can apply after signing in.'}</Text>
      {!challenge ? <><Text style={ui.label}>Phone number</Text><TextInput accessibilityLabel="Phone number" textContentType="telephoneNumber" autoComplete="tel" keyboardType="phone-pad" value={phone} editable={!disabled} onChangeText={setPhone} placeholder="0712 345 678" style={ui.input} /></> : <><Text style={ui.label}>Verification code</Text><TextInput accessibilityLabel="Verification code" textContentType="oneTimeCode" autoComplete="sms-otp" keyboardType="number-pad" maxLength={6} value={otp} onChangeText={setOTP} editable={!disabled} style={ui.input} /></>}
      {notice ? <Text accessibilityLiveRegion="polite" style={ui.body}>{notice}</Text> : null}
      <Action label={pending ? 'Please wait…' : challenge ? 'Verify and continue' : 'Send verification code'} onPress={submit} disabled={disabled || (challenge ? otp.length !== 6 : !phone.trim())} />
      {challenge ? <Action label="Use a different number or request a new code" secondary disabled={disabled} onPress={() => {setChallenge(''); setOTP(''); setNotice('');}} /> : null}
    </View>
    <Action label={advanced ? 'Hide connection options' : 'Have an app code? / Connection settings'} secondary onPress={() => setAdvanced(!advanced)} disabled={disabled} />
    {advanced && <View style={ui.card}>
      <Text style={ui.label}>Service address</Text><TextInput accessibilityLabel="Service address" value={server} onChangeText={value => {onServer(value); setChallenge(''); setNotice('');}} autoCapitalize="none" autoCorrect={false} keyboardType="url" editable={!disabled} style={ui.input} />
      <Text style={ui.label}>Existing one-time app code</Text><TextInput accessibilityLabel="Existing one-time app code" value={appCode} onChangeText={setAppCode} autoCapitalize="none" autoCorrect={false} secureTextEntry editable={!disabled} style={ui.input} />
      <Action label="Connect with app code" secondary onPress={connectCode} disabled={disabled || appCode.trim().length !== 43} />
    </View>}
    <Text style={ui.small}>Your location is used for nearby requests and live delivery updates only when you enable sharing.</Text>
  </ScrollView>;
}

export function ApplicationScreen({account, busy, onApply, onRefresh, onLogout}: {
  account: AccountProfile; busy: boolean; onApply: () => void; onRefresh: () => void; onLogout: () => void;
}) {
  const pending = account.rider_status === 'pending';
  return <ScrollView contentContainerStyle={ui.page}>
    <Text style={ui.eyebrow}>SHOPPING AGENT / RIDER</Text><Text accessibilityRole="header" style={ui.title}>{pending ? 'Application received' : 'Become a shopping rider'}</Text>
    <View style={ui.card}><Text style={ui.label}>{account.name || account.phone || 'Your rider account'}</Text>
      <Text style={ui.body}>{pending ? 'Our team is reviewing your application. Your dashboard will appear here once you are approved.' : account.rider_status === 'rejected' ? 'Your previous application was not approved. You can submit a new application for review.' : 'Shop customer baskets at nearby supermarkets and deliver them to their door. Apply below to get started.'}</Text>
      <Action label={pending ? 'Check approval status' : 'Submit rider application'} onPress={pending ? onRefresh : onApply} disabled={busy} />
    </View>
    <Text style={ui.small}>Administrator approval is required before you can receive customer details or accept shopping requests.</Text>
    <Action label="Sign out" secondary onPress={onLogout} disabled={busy} />
  </ScrollView>;
}
