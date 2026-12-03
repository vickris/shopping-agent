import type {ReactNode} from 'react';
import {Pressable, StyleSheet, Text, View} from 'react-native';

export const palette = {
  ink: '#153043', muted: '#526371', brand: '#176c56', brandSoft: '#e9f3ee',
  background: '#f4f7f6', surface: '#ffffff', line: '#d9e2df',
  warning: '#805400', warningSoft: '#fff4dc', danger: '#a52e2e',
};
export const ui = StyleSheet.create({
  page: {padding: 20, gap: 20, paddingBottom: 32, width: '100%', maxWidth: 760, alignSelf: 'center'},
  row: {flexDirection: 'row', alignItems: 'center', justifyContent: 'space-between', gap: 12, flexWrap: 'wrap'},
  stack: {gap: 12}, card: {backgroundColor: palette.surface, borderWidth: 1, borderColor: palette.line, borderRadius: 8, padding: 20, gap: 12},
  eyebrow: {fontSize: 11, lineHeight: 16, letterSpacing: 1.2, fontWeight: '700', color: palette.brand},
  title: {fontSize: 28, lineHeight: 36, fontWeight: '700', color: palette.ink},
  heading: {fontSize: 20, lineHeight: 28, fontWeight: '700', color: palette.ink},
  label: {fontSize: 14, lineHeight: 20, fontWeight: '600', color: palette.ink},
  body: {fontSize: 15, lineHeight: 23, color: palette.muted},
  small: {fontSize: 12, lineHeight: 18, color: palette.muted},
  amount: {fontSize: 24, lineHeight: 32, fontWeight: '700', color: palette.ink, fontVariant: ['tabular-nums']},
  input: {minHeight: 48, padding: 12, borderWidth: 1, borderColor: '#96aaa1', borderRadius: 6, fontSize: 16, color: palette.ink, backgroundColor: palette.surface},
  divider: {height: 1, backgroundColor: palette.line},
  notice: {padding: 16, backgroundColor: palette.brandSoft, borderLeftWidth: 3, borderLeftColor: palette.brand, borderRadius: 4},
});
export function Action({label, onPress, secondary = false, disabled = false, destructive = false}: {
  label: string; onPress: () => void; secondary?: boolean; disabled?: boolean; destructive?: boolean;
}) {
  return <Pressable accessibilityRole="button" accessibilityState={{disabled}} disabled={disabled} onPress={onPress}
    style={({pressed}) => [styles.button, secondary && styles.secondary, destructive && styles.destructive, disabled && styles.disabled, pressed && !disabled && styles.pressed]}>
    <Text style={[styles.buttonText, secondary && styles.secondaryText, destructive && styles.destructiveText]}>{label}</Text>
  </Pressable>;
}
export function Badge({children, warning = false}: {children: ReactNode; warning?: boolean}) {
  return <View style={[styles.badge, warning && styles.warning]}><Text style={[styles.badgeText, warning && styles.warningText]}>{children}</Text></View>;
}
export function Empty({title, children}: {title: string; children: ReactNode}) {
  return <View style={ui.card}><Text accessibilityRole="header" style={ui.heading}>{title}</Text><Text style={ui.body}>{children}</Text></View>;
}
export const statusLabel = (status: string) => ({assigned: 'Ready to shop', shopping: 'Shopping', at_counter: 'At the counter', out_for_delivery: 'On delivery', delivered: 'Delivered', cancelled: 'Cancelled'}[status] || status.replaceAll('_', ' '));
export const currency = (value: string | null | undefined) => value == null ? 'Pending' : `KES ${Number(value).toLocaleString('en-KE', {minimumFractionDigits: 2, maximumFractionDigits: 2})}`;
const styles = StyleSheet.create({
  button: {minHeight: 48, paddingHorizontal: 16, paddingVertical: 12, borderRadius: 6, borderWidth: 1, borderColor: palette.brand, backgroundColor: palette.brand, justifyContent: 'center', alignItems: 'center'},
  secondary: {backgroundColor: palette.surface, borderColor: palette.line}, buttonText: {fontSize: 15, lineHeight: 22, fontWeight: '600', color: palette.surface, textAlign: 'center'},
  secondaryText: {color: palette.ink}, destructive: {backgroundColor: palette.surface, borderColor: palette.line}, destructiveText: {color: palette.danger},
  disabled: {opacity: 0.45}, pressed: {opacity: 0.75}, badge: {paddingVertical: 4, paddingHorizontal: 8, backgroundColor: palette.brandSoft, borderRadius: 4, alignSelf: 'flex-start'},
  badgeText: {fontSize: 12, lineHeight: 18, fontWeight: '600', color: palette.brand}, warning: {backgroundColor: palette.warningSoft}, warningText: {color: palette.warning},
});
