// The panel's areas as the transitions read them (state/update.ts): where the list and the detail
// are, in rows and columns of the pane. model/layout.ts computes them for the Ink panel.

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
