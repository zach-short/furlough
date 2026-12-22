// Ember glow ported from Shared/UI/Theme.swift; moved via transform only, so it animates on
// the compositor with no repaint.

export function startWall(wall: HTMLElement) {
  const ember = wall.querySelector<HTMLElement>('.wall-ember');
  if (!ember) return;
  if (matchMedia('(prefers-reduced-motion: reduce)').matches) return;

  let W = wall.clientWidth, H = wall.clientHeight;
  addEventListener('resize', () => { W = wall.clientWidth; H = wall.clientHeight; });

  const t0 = performance.now() / 1000 - 40;
  let last = 0;

  const center = (phase: number) => {
    const angle = (phase / 103) * 2 * Math.PI + 0.18 * Math.sin((phase / 32) * 2 * Math.PI);
    const reach = 0.86 + 0.2 * Math.sin((phase / 41) * 2 * Math.PI);
    return { x: 0.5 + 0.7 * reach * Math.cos(angle), y: 0.5 + 0.56 * reach * Math.sin(angle) };
  };

  const frame = (now: number) => {
    requestAnimationFrame(frame);
    if (now - last < 33) return;
    last = now;
    const { x, y } = center(now / 1000 - t0);
    ember.style.transform = `translate3d(${(x - 0.58) * W}px, ${(y - 0.35) * H}px, 0)`;
  };
  requestAnimationFrame(frame);
}
