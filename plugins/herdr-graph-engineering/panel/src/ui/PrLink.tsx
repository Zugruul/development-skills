// A pull request reference on a lane row: "#696" bold, underlined, in the link
// colour, and an OSC 8 hyperlink to its URL (terminals that know OSC 8 show their
// own link cursor). The state words keep their PR tone colour beside it.
// Under the mouse pointer the number turns near-white (theme.linkHover).

import {Text} from 'ink';
import type {PrTone} from '../model/derive.js';
import {prColor, theme} from './theme.js';

/** The OSC 8 hyperlink escape around `text`. */
export function osc8(url: string, text: string): string {
  return url ? `\x1b]8;;${url}\x07${text}\x1b]8;;\x07` : text;
}

interface Props {
  readonly label: string;
  readonly tone: PrTone;
  readonly url: string;
  readonly hovered: boolean;
}

export function PrLink({label, tone, url, hovered}: Props) {
  // prLabel gives "#696 draft · checks fail": the number, then the state words
  const cut = label.indexOf(' ');
  const num = cut < 0 ? label : label.slice(0, cut);
  const rest = cut < 0 ? '' : label.slice(cut);
  return (
    <Text wrap="truncate-end">
      <Text color={prColor[tone]}>● </Text>
      <Text bold underline color={hovered ? theme.linkHover : theme.link}>{osc8(url, num)}</Text>
      <Text color={prColor[tone]}>{rest}</Text>
    </Text>
  );
}
