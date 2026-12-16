// Text fitting for the printed card. measure(text) returns the drawn width of text.

// Shortens text with an ellipsis until it fits maxWidth.
export function ellipsize(measure, text, maxWidth) {
  if (measure(text) <= maxWidth) return text;
  let chars = [...text];
  while (chars.length && measure(`${chars.join("").trimEnd()}…`) > maxWidth) chars = chars.slice(0, -1);
  return chars.length ? `${chars.join("").trimEnd()}…` : "";
}

// Breaks text into at most maxLines lines of maxWidth; the last line is ellipsized if needed.
// Returns { lines, fits } where fits is false when anything was cut.
export function wrapLines(measure, text, maxWidth, maxLines) {
  const words = text.split(/\s+/).filter(Boolean);
  const lines = [];
  let index = 0;
  while (index < words.length && lines.length < maxLines) {
    let line = words[index++];
    while (index < words.length && measure(`${line} ${words[index]}`) <= maxWidth) line += ` ${words[index++]}`;
    lines.push(line);
  }
  const rest = words.slice(index).join(" ");
  const fits = !rest && lines.every((line) => measure(line) <= maxWidth);
  if (!fits) {
    const last = lines.length - 1;
    lines.forEach((line, i) => { lines[i] = ellipsize(measure, i === last && rest ? `${line} ${rest}` : line, maxWidth); });
  }
  return { lines, fits };
}
