// asciichart 1.5.25 (MIT) has no types of its own: the one function the data pane uses.
declare module 'asciichart' {
  export interface PlotConfig {
    min?: number;
    max?: number;
    offset?: number;
    padding?: string;
    height?: number;
    colors?: readonly string[];
    symbols?: readonly string[];
    format?: (x: number, i: number) => string;
  }
  const asciichart: {plot(series: number[] | number[][], cfg?: PlotConfig): string};
  export default asciichart;
}
