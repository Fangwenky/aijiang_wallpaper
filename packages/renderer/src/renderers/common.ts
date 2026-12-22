import type { FrameState, RendererKind } from '../types';

export interface StageRenderer {
  readonly kind: RendererKind;
  readonly backendInfo: Record<string, unknown>;
  mount(host: HTMLElement): Promise<void>;
  render(frame: FrameState): void;
  destroy(): Promise<void> | void;
}
