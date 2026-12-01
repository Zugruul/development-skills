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
export const POPUP_FIXED_ROWS = {answer: 4, help: 2, alerts: 2} as const;

/** Rows for a detail tab's body: header and tab bar take 2, one blank row. */
export function detailBodyRows(listHeight: number): number {
  return Math.max(2, listHeight - 3);
}
