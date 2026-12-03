import {useState} from 'react';
import {Alert, Text, TextInput, View} from 'react-native';
import type {Job} from '../api';
import {Action, Badge, currency, statusLabel, ui} from './ui';

export type JobAction = {path: string; body: Record<string, unknown>};
export function JobDetail({job, busy, onAction, sharing, backgroundTracking, onShare}: {
  job: Job; busy: boolean; onAction: (action: JobAction) => Promise<boolean>;
  sharing: boolean; backgroundTracking: boolean; onShare: () => void;
}) {
  const [replacement, setReplacement] = useState<number | null>(null);
  const [name, setName] = useState('');
  const [price, setPrice] = useState('');
  const readonly = ['delivered', 'cancelled'].includes(job.status);
  const action = (suffix: string, body: Record<string, unknown>) => onAction({path: `/jobs/${job.id}/${suffix}`, body});
  function confirm(status: string) {
    Alert.alert(status === 'delivered' ? 'Confirm delivery' : 'Start delivery?', status === 'delivered'
      ? 'Confirm that the customer has received their groceries. This completes the job.'
      : 'Continue only after the purchase and payment arrangement have been confirmed with operations.', [
      {text: 'Not yet', style: 'cancel'}, {text: status === 'delivered' ? 'Confirm delivered' : 'Start delivery', onPress: () => void action('advance', {status, confirmed: true})},
    ]);
  }
  if (!job.items) return <View style={ui.card}><Text style={ui.heading}>Job details unavailable</Text><Text style={ui.body}>This server needs the rider workspace update before shopping and delivery controls are available in the app. Pull down to refresh after the update.</Text></View>;
  return <View style={ui.stack}>
    <View style={ui.card}>
      <View style={ui.row}><Text style={ui.eyebrow}>ORDER {job.id.slice(0, 8).toUpperCase()}</Text><Badge>{statusLabel(job.status)}</Badge></View>
      <Text accessibilityRole="header" style={ui.heading}>{job.pickup_branch_name || `${job.store[0].toUpperCase()}${job.store.slice(1)} pickup`}</Text>
      <Text style={ui.small}>PICKUP → DELIVERY</Text><Text style={ui.label}>{job.address || 'Delivery details are loading'}</Text>
      <Text style={ui.body}>{job.customer_name} {job.phone ? `· ${job.phone}` : ''}</Text>
      {job.instructions ? <View style={ui.notice}><Text style={ui.label}>Customer instructions</Text><Text style={ui.body}>{job.instructions}</Text></View> : null}
    </View>
    <View style={ui.card}>
      <View style={ui.row}><Text accessibilityRole="header" style={ui.heading}>Shopping list</Text><Text style={ui.small}>{job.items?.length || 0} items</Text></View>
      {(job.items || []).map((item, index) => <View key={index} style={ui.stack}>
        <View style={ui.divider} />
        <View style={ui.row}><Text style={ui.label}>{item.packs} × {item.name}</Text><Badge warning={Boolean(item.proposal)}>{item.proposal ? 'Awaiting approval' : item.fulfillment === 'collected' ? 'Collected' : item.fulfillment === 'omitted' ? 'Removed' : 'To collect'}</Badge></View>
        <Text style={ui.body}>{currency(item.expected_price)} / pack · {currency(item.line_total)}</Text>
        {item.proposal ? <Text style={ui.body}>{item.proposal.kind === 'replace' ? `Requested: ${item.proposal.name} at ${currency(item.proposal.price)} per pack.` : 'Removal requested.'} Waiting for the customer’s decision.</Text> : null}
        {job.status === 'shopping' && !item.proposal && item.fulfillment !== 'omitted' && <>
          <View style={ui.row}>
            <Action label={item.fulfillment === 'collected' ? 'Collected' : 'Mark collected'} disabled={busy || item.fulfillment === 'collected'} onPress={() => void action(`items/${index}`, {action: 'collect'})} />
            <Action label="Item unavailable" secondary disabled={busy} onPress={() => Alert.alert('Request item removal?', 'The customer must approve removal before you can finish shopping.', [{text: 'Keep item', style: 'cancel'}, {text: 'Request removal', onPress: () => void action(`items/${index}`, {action: 'unavailable'})}])} />
          </View>
          <Action label={replacement === index ? 'Cancel replacement' : 'Suggest replacement / price change'} secondary disabled={busy} onPress={() => {setReplacement(replacement === index ? null : index); setName(item.name); setPrice(item.expected_price);}} />
          {replacement === index && <View style={ui.stack}>
            <Text style={ui.label}>Replacement name</Text><TextInput accessibilityLabel="Replacement name" style={ui.input} value={name} onChangeText={setName} maxLength={200} editable={!busy} />
            <Text style={ui.label}>Price per pack (KES)</Text><TextInput accessibilityLabel="Replacement price per pack in KES" style={ui.input} value={price} onChangeText={setPrice} keyboardType="decimal-pad" editable={!busy} />
            <Action label="Request customer approval" disabled={busy || !name.trim() || !/^\d+(\.\d{1,2})?$/.test(price)} onPress={async () => {if (await action(`items/${index}`, {action: 'replace', name: name.trim(), price})) setReplacement(null);}} />
          </View>}
        </>}
      </View>)}
      <View style={ui.divider} /><View style={ui.row}><Text style={ui.body}>Basket subtotal</Text><Text style={ui.heading}>{currency(job.subtotal)}</Text></View>
      <View style={ui.row}><Text style={ui.body}>Collected subtotal</Text><Text style={ui.label}>{currency(job.collected_subtotal)}</Text></View>
    </View>
    {!readonly && <View style={ui.card}>
      <Text accessibilityRole="header" style={ui.heading}>Next step</Text>
      {job.status === 'assigned' && <><Text style={ui.body}>Head to the pickup branch. Start shopping when you are ready to collect the customer’s basket.</Text><Action label="Start shopping" disabled={busy} onPress={() => void action('advance', {status: 'shopping'})} /></>}
      {job.status === 'shopping' && <><Text style={ui.body}>{job.items_complete ? 'Your checklist is complete. Send the basket total for customer approval.' : 'Collect each item or get customer approval to remove it. At least one item must be collected.'}</Text><Text style={ui.amount}>{currency(job.subtotal)}</Text><Action label="At counter · request total approval" disabled={busy || !job.items_complete} onPress={() => void action('advance', {status: 'at_counter'})} /></>}
      {job.status === 'at_counter' && <><Badge warning={!job.counter_approved}>{job.counter_approved ? 'Customer total approved' : 'Waiting for customer approval'}</Badge><Text style={ui.amount}>{currency(job.actual_total)}</Text><Text style={ui.body}>Confirm the payment arrangement with operations before purchasing. Approval of the total does not collect payment.</Text><Action label="Purchase confirmed · start delivery" disabled={busy || !job.counter_approved} onPress={() => confirm('out_for_delivery')} /></>}
      {job.status === 'out_for_delivery' && <><Text style={ui.body}>{backgroundTracking ? 'Live delivery location is shared, including while your phone is locked.' : sharing ? 'Live location sharing is on. Keep the app open.' : 'Share your live location so the customer can follow your arrival.'}</Text><Action secondary label={sharing ? 'Stop sharing delivery location' : 'Enable live delivery tracking'} disabled={busy} onPress={onShare} /><Action label="Confirm delivered" disabled={busy} onPress={() => confirm('delivered')} /></>}
    </View>}
    <Text style={ui.small}>Delivery fees and payment arrangements are confirmed separately. This app does not collect payment.</Text>
  </View>;
}
