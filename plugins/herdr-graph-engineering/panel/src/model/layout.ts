// Sizes shared by the views and by update() (for clamping a scroll), so both
// agree on how many rows a view has.

import {DETAIL_TABS, type DetailTab} from '../state/intent.js';

/** The popup's outer width for a pane. */
export function popupWidth(columns: number): number {
  return Math.max(30, Math.min(columns - 4, 72));
}

/** Columns for text inside a popup: the border and one space each side. */
export function popupTextWidth(columns: number): number {
  return popupWidth(columns) - 4;
}

/** Rows inside a popup's border; it starts 2 rows down and stops above the footer. */
export function popupInnerRows(listHeight: number): number {
  return Math.max(3, listHeight - 4);
}

/** Rows a popup keeps for fixed lines (title, hints, the draft), by kind. */
export const POPUP_FIXED_ROWS = {answer: 4, help: 2, alerts: 2} as const;

/** Rows for a detail tab's body: header and tab bar take 2, one blank row. */
export function detailBodyRows(listHeight: number): number {
  return Math.max(2, listHeight - 3);
}

/** A pane this wide shows the selected lane beside the list. */
export const WIDE_AT = 110;

/** List and preview widths: a wide pane shows the selected lane beside the list. */
export function splitWidth(columns: number): {list: number; preview: number} {
  if (columns < WIDE_AT) return {list: columns - 2, preview: 0};
  const list = Math.max(48, Math.floor(columns * 0.46));
  return {list, preview: columns - list - 5};
}

/** Where a detail view is drawn, in content cells (line 0 is the pane's first line, column 0 is after the left padding). */
export interface DetailBox {
  readonly top: number;
  readonly left: number;
  readonly width: number;
  readonly height: number;
}

/** What the list area holds: the list's rows and width, and the detail (or the wide preview) if any. */
export interface PanelLayout {
  readonly listRows: number;
  readonly listWidth: number;
  readonly detail: DetailBox | null;
}

/** Rows the list keeps above an open detail in a narrow pane: about a third, at most 12, and the detail keeps 6. */
export function listRowsAboveDetail(listHeight: number): number {
  return Math.max(0, Math.min(12, Math.floor(listHeight * 0.3), listHeight - 6));
}

/**
 * The list area's layout. A wide pane: the list on the left, the detail (or
 * the preview) on the right. A narrow pane in the detail: the list on top, a
 * divider line, the detail below, so the lanes stay in view.
 */
export function panelLayout(columns: number, listHeight: number, mode: 'list' | 'detail'): PanelLayout {
  const {list, preview} = splitWidth(columns);
  if (preview > 0) return {listRows: listHeight, listWidth: list, detail: {top: 0, left: list + 3, width: preview, height: listHeight}};
  if (mode === 'list') return {listRows: listHeight, listWidth: list, detail: null};
  const listRows = listRowsAboveDetail(listHeight);
  const top = listRows > 0 ? listRows + 1 : 0;
  return {listRows, listWidth: list, detail: {top, left: 0, width: columns - 2, height: listHeight - top}};
}

/** A tab's name on the tab bar: the first 3 letters in a detail narrower than 32 columns. */
export function tabLabel(tab: DetailTab, width: number): string {
  return width < 32 ? tab.slice(0, 3) : tab;
}

/** The tab under a column of the tab bar (0 is the bar's first cell), or null. Each tab is drawn " name ". */
export function tabAt(col: number, width: number): DetailTab | null {
  let x = 0;
  for (const t of DETAIL_TABS) {
    const w = tabLabel(t, width).length + 2;
    if (col >= x && col < x + w) return t;
    x += w;
  }
  return null;
}
