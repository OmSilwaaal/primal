// Reads a photo scan's JSON while the model is still writing it, so the app can show each food as soon as it's
// written instead of after the whole list (the model takes a few seconds to write six foods).
//
// The reply's shape is fixed by ScanReply: { "mealName", "photoKind", "items": [ {...}, {...} ] }, keys in that order
// (structured outputs keep the schema's order). Foods grouped as "dishes": [ { "dish", "items": [...] } ] work too.
// The parser follows strings and nesting, and hands back the meal header once the list opens and each item once it
// closes, with the name of the dish it's in. Nothing it returns is trusted: callers check items against the schema
// and clean them as they would the finished reply.

export type Found = {
  meal?: { mealName?: unknown; photoKind?: unknown };
  items: Array<{ raw: unknown; dish?: string }>;
};

type Frame = {
  array: boolean;
  /** The key this container is the value of (for an array's elements, the array's key). */
  key: string;
  start: number;
  /** Objects: whether the next string is a key, the last key read, and the string values read so far. */
  expectKey: boolean;
  lastKey: string;
  strings: Record<string, string>;
};

export class ScanStreamParser {
  private text = "";
  private at = 0;
  private stack: Frame[] = [];
  private inString = false;
  private escaped = false;
  private stringStart = -1;
  private mealSent = false;

  /** Adds the next piece of the model's text; returns whatever became complete. */
  push(chunk: string): Found {
    const out: Found = { items: [] };
    this.text += chunk;
    for (; this.at < this.text.length; this.at++) {
      const c = this.text[this.at];
      const top = this.stack[this.stack.length - 1];
      if (this.inString) {
        if (this.escaped) this.escaped = false;
        else if (c === "\\") this.escaped = true;
        else if (c === '"') {
          this.inString = false;
          if (top && !top.array) {
            let value = "";
            try {
              value = JSON.parse(this.text.slice(this.stringStart, this.at + 1));
            } catch { /* leave empty */ }
            if (top.expectKey) top.lastKey = value;
            else top.strings[top.lastKey] = value;
          }
        }
        continue;
      }
      if (c === '"') {
        this.inString = true;
        this.stringStart = this.at;
      } else if (c === ":") {
        if (top && !top.array) top.expectKey = false;
      } else if (c === ",") {
        if (top && !top.array) top.expectKey = true;
      } else if (c === "{" || c === "[") {
        const key = !top ? "" : top.array ? top.key : top.lastKey;
        this.stack.push({ array: c === "[", key, start: this.at, expectKey: c === "{", lastKey: "", strings: {} });
        if (c === "[" && this.stack.length === 2 && (key === "dishes" || key === "items") && !this.mealSent) {
          this.mealSent = true;
          try {
            out.meal = JSON.parse(this.text.slice(0, this.at) + "[]}");
          } catch { /* the finished reply still carries it */ }
        }
      } else if (c === "}" || c === "]") {
        const closed = this.stack.pop();
        const parent = this.stack[this.stack.length - 1];
        if (closed && !closed.array && parent?.array && parent.key === "items") {
          const holder = this.stack[this.stack.length - 2];
          try {
            const raw = JSON.parse(this.text.slice(closed.start, this.at + 1));
            out.items.push({ raw, dish: holder && !holder.array ? holder.strings["dish"] : undefined });
          } catch { /* skipped: the finished reply is the record */ }
        }
      }
    }
    return out;
  }
}
