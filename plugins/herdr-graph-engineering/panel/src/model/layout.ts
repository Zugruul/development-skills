// Sizes shared by the views and by update() (for clamping a scroll), so both
// agree on how many rows a view has.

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
export const POPUP_FIXED_ROWS = {answer: 4, help: 2, alerts: 2, outline: 2, stats: 2, why: 2, rounds: 2} as const;

/** Rows for a detail tab's body: header and tab bar take 2, one blank row, and the action bar the last row. */
export function detailBodyRows(listHeight: number): number {
  return Math.max(2, listHeight - 4);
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
  /** The pane line of the list's first row (rows above it, such as an overview strip, push it down). */
  readonly listTop: number;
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
export function panelLayout(columns: number, listHeight: number, mode: 'list' | 'detail', listTop = 0, zoom = false): PanelLayout {
  const {list, preview} = splitWidth(columns);
  if (preview > 0) return {listTop, listRows: listHeight, listWidth: list, detail: {top: listTop, left: list + 3, width: preview, height: listHeight}};
  if (mode === 'list') return {listTop, listRows: listHeight, listWidth: list, detail: null};
  // zoom (z): the detail takes the whole list area
  const listRows = zoom ? 0 : listRowsAboveDetail(listHeight);
  const top = listRows > 0 ? listRows + 1 : 0;
  return {listTop, listRows, listWidth: list, detail: {top: listTop + top, left: 0, width: columns - 2, height: listHeight - top}};
}

/**
 * The rows the panel draws in a pane of `rows`: one less, so Ink never gets a
 * frame as tall as the terminal. A frame that tall makes Ink clear the whole
 * screen on every render (a visible flash); a shorter one gets its normal
 * line-by-line redraw, and a render that changes nothing writes nothing.
 */
export function frameRows(rows: number): number {
  return Math.max(1, rows - 1);
}
