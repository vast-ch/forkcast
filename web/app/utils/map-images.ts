/**
 * The pictures the map draws with, made on a canvas the first time the map
 * asks for one (MapLibre's `styleimagemissing`), by id. Names and dates are
 * pictures too, in the page's own fonts: MapLibre's own text needs font files
 * served from somewhere, and colour emoji don't come in those at all.
 */

export interface MapImage {
  data: ImageData;
  pixelRatio: number;
}

/** Ids of the pictures, built here so the map and this file agree. The
 * free text (a name, an emoji) comes last: it may hold a `:` itself. */
export const imageId = {
  rain: (px: number, emoji: string) => `rain:${px}:${emoji}`,
  place: (isCapital: boolean, name: string) =>
    `place:${isCapital ? 1 : 0}:${name}`,
  date: (text: string) => `date:${text}`,
  triangle: (fill: string, ring: string) => `triangle:${ring}:${fill}`,
  arrow: (color: string) => `arrow:${color}`,
};

/** A place's dot sits this far from its picture's left edge (see `place`). */
export const PLACE_DOT_X = 4;

const INK = '#17212b';

/** The picture for `id`, or undefined if it isn't one of these. */
export function mapImage(id: string): MapImage | undefined {
  const [kind, param = '', ...rest] = id.split(':');
  const text = rest.join(':');
  switch (kind) {
    case 'rain':
      return emoji(text, Number(param));
    case 'place':
      return place(text, param === '1');
    case 'date':
      return date([param, ...rest].join(':'));
    case 'triangle':
      return triangle(text, param);
    case 'arrow':
      return arrow([param, ...rest].join(':'));
    default:
      return undefined;
  }
}

/** Draw `paint` on a canvas `width` × `height` CSS pixels, sharp on this screen. */
function picture(
  width: number,
  height: number,
  paint: (ctx: CanvasRenderingContext2D) => void,
): MapImage {
  const ratio = Math.max(1, Math.round(window.devicePixelRatio || 1));
  const canvas = document.createElement('canvas');
  canvas.width = Math.ceil(width * ratio);
  canvas.height = Math.ceil(height * ratio);
  const ctx = canvas.getContext('2d')!;
  ctx.scale(ratio, ratio);
  paint(ctx);
  return {
    data: ctx.getImageData(0, 0, canvas.width, canvas.height),
    pixelRatio: ratio,
  };
}

/** A font of the page's, as the stylesheet names it. */
function font(token: string, px: number, weight = 400): string {
  const family = getComputedStyle(document.documentElement)
    .getPropertyValue(token)
    .trim();
  return `${weight} ${px}px ${family || 'sans-serif'}`;
}

function textWidth(text: string, cssFont: string): number {
  const ctx = document.createElement('canvas').getContext('2d')!;
  ctx.font = cssFont;
  return ctx.measureText(text).width;
}

/** A rainy-day emoji, `px` tall. Clouds are white and grey: a soft shadow
 * keeps them apart from pale land. */
function emoji(text: string, px: number): MapImage {
  const size = px + 8;
  return picture(size, size, (ctx) => {
    ctx.font = `${px}px sans-serif`;
    ctx.textAlign = 'center';
    ctx.textBaseline = 'middle';
    ctx.shadowColor = 'rgb(0 0 0 / 0.45)';
    ctx.shadowBlur = 3;
    ctx.fillText(text, size / 2, size / 2);
  });
}

/** A town: a dot, and its name beside it with a white halo that keeps it
 * readable over any colour. Capitals a little bigger and bolder. */
function place(name: string, isCapital: boolean): MapImage {
  const px = isCapital ? 11 : 10;
  const cssFont = font('--font-body', px, isCapital ? 600 : 400);
  const x = PLACE_DOT_X + 5;
  const height = px + 8;
  return picture(x + textWidth(name, cssFont) + 4, height, (ctx) => {
    ctx.beginPath();
    ctx.arc(PLACE_DOT_X, height / 2, 2, 0, 2 * Math.PI);
    ctx.fillStyle = INK;
    ctx.strokeStyle = '#fff';
    ctx.lineWidth = 1;
    ctx.fill();
    ctx.stroke();
    ctx.font = cssFont;
    ctx.textBaseline = 'middle';
    ctx.lineJoin = 'round';
    ctx.lineWidth = 3;
    ctx.strokeText(name, x, height / 2);
    ctx.fillStyle = INK;
    ctx.fillText(name, x, height / 2);
  });
}

/** A date over a night stop: a small dark tag. */
function date(text: string): MapImage {
  const cssFont = font('--font-body', 10, 600);
  const width = textWidth(text, cssFont) + 8;
  const height = 15;
  return picture(width, height, (ctx) => {
    ctx.fillStyle = 'rgb(23 33 43 / 0.85)';
    ctx.beginPath();
    ctx.roundRect(0, 0, width, height, 3);
    ctx.fill();
    ctx.font = cssFont;
    ctx.fillStyle = '#fff';
    ctx.textAlign = 'center';
    ctx.textBaseline = 'middle';
    ctx.fillText(text, width / 2, height / 2 + 0.5);
  });
}

/** A night stop with a rest day next: a triangle in the day's colour, ringed,
 * with the white glow every stop has. */
function triangle(fill: string, ring: string): MapImage {
  return picture(18, 17, (ctx) => {
    ctx.translate(2, 2);
    ctx.beginPath();
    ctx.moveTo(7, 1.5);
    ctx.lineTo(13, 11.5);
    ctx.lineTo(1, 11.5);
    ctx.closePath();
    ctx.shadowColor = 'rgb(255 255 255 / 0.9)';
    ctx.shadowBlur = 2;
    ctx.fillStyle = fill;
    ctx.strokeStyle = ring;
    ctx.lineWidth = 2;
    ctx.lineJoin = 'round';
    ctx.fill();
    ctx.stroke();
  });
}

/** An arrow's length and its head, px: the same for every wind. */
const ARROW = 11;
const HEAD = 6;

/** A wind arrow pointing up (north), in its speed's colour with a dark edge
 * that keeps the light ones readable; the map turns it to the wind. */
function arrow(color: string): MapImage {
  const size = ARROW + 12;
  return picture(size, size, (ctx) => {
    const c = size / 2;
    const tip = c - ARROW / 2;
    ctx.beginPath();
    ctx.moveTo(c, c + ARROW / 2);
    ctx.lineTo(c, tip);
    ctx.moveTo(c - HEAD * 0.6, tip + HEAD);
    ctx.lineTo(c, tip);
    ctx.lineTo(c + HEAD * 0.6, tip + HEAD);
    ctx.lineCap = 'round';
    ctx.lineJoin = 'round';
    ctx.strokeStyle = 'rgb(0 0 0 / 0.6)';
    ctx.lineWidth = 5.5;
    ctx.stroke();
    ctx.strokeStyle = color;
    ctx.lineWidth = 3.25;
    ctx.stroke();
  });
}
