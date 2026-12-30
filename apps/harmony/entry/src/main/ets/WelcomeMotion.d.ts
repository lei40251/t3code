export interface Layer {
  name: string;
  width: number;
  height: number;
  index?: number;
}
export interface Frame {
  x: number;
  y: number;
  opacity: number;
  scaleX: number;
  scaleY: number;
  rotation: number;
}
export const duration: number;
export const layers: Layer[];
export function contentOpacity(ms: number): number;
export function motion(layer: Layer, ms: number): Frame;
