export type Tone = 'neutral' | 'warning' | 'danger'

export function cleanText(output: string): string {
  return output
    .replace(/(?:\x1b\[|\x9b)[0-?]*[ -/]*[@-~]/g, '')
    .replace(/(?:\x1b\]|\x9d)[^\x07\x1b\x9c]*(?:\x07|\x1b\\|\x9c)/g, '')
    .replace(/[\x00-\x08\x0b-\x1f\x7f-\x9f\u202a-\u202e\u2066-\u2069]/g, '')
}

export function plainLine(output: string): string {
  return cleanText(output)
    .split('\n')
    .map((line) => line.trim())
    .find(Boolean) ?? ''
}

export function shorten(text: string, limit = 64): string {
  if (text.length <= limit) return text
  return `${text.slice(0, limit - 1).replace(/[\uD800-\uDBFF]$/, '').trimEnd()}…`
}

export function statusTone(line: string, nearLimit: boolean, deadSubs: string[], failed = false): Tone {
  if (failed || deadSubs.length) return 'danger'
  return /\bpile: [^│]*\b[1-9]\d* waiting\)/.test(line) || nearLimit ? 'warning' : 'neutral'
}
