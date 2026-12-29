// A pull request reference on a lane row: "#696" bold, underlined, in the colour of
// its merge status (the link colour while that is not known), and an OSC 8 hyperlink
// to its URL (terminals that know OSC 8 show their own link cursor).
// Under the mouse pointer the number turns near-white (theme.linkHover).

import {Text} from 'ink';
import {prParts, type PrTone} from '../model/derive.js';
import {CONFLICT_MARK, withMarks, type Markable} from '../model/pr-mark.js';
import {prColor, prNumColor, theme} from './theme.js';

/** The OSC 8 hyperlink escape around `text`. */
export function osc8(url: string, text: string): string {
  return url ? `\x1b]8;;${url}\x07${text}\x1b]8;;\x07` : text;
}

interface Props {
  readonly label: string;
  readonly tone: PrTone;
  readonly url: string;
  readonly hovered: boolean;
  /** It conflicts with its base: a red * after the number, no part of the link. */
  readonly conflict?: boolean;
  /** The columns of the row; a * never cuts more of it. */
  readonly width?: number;
}

/** The red * after the number of a pull request that conflicts (model/pr-mark.ts). */
export const ConflictMark = () => <Text color={theme.red}>{CONFLICT_MARK}</Text>;

/** The number of a pull request: the link itself. */
export function PrNumber({text, url, hovered, tone}: {readonly text: string; readonly url: string; readonly hovered: boolean; readonly tone: PrTone}) {
  return <Text bold underline color={hovered ? theme.linkHover : prNumColor[tone]}>{osc8(url, text)}</Text>;
}

export function PrLink({label, tone, url, hovered, conflict = false, width = Number.POSITIVE_INFINITY}: Props) {
  // prLabel gives "#696 draft · checks fail": the number, then the state words
  const {num, rest} = prParts(label);
  const line = withMarks<Markable>([{text: '● '}, {text: num, ...(conflict ? {conflict: true} : {})}, {text: rest}], width, {text: CONFLICT_MARK, star: true}).slice(2);
  return (
    <Text wrap="truncate-end">
      <Text color={prColor[tone]}>● </Text>
      <PrNumber text={num} url={url} hovered={hovered} tone={tone} />
      {line.map((s, i) => (s.star ? <ConflictMark key={i} /> : <Text key={i} color={prColor[tone]}>{s.text}</Text>))}
    </Text>
  );
}
