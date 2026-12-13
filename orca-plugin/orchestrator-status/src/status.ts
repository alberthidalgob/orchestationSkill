export type Tone = 'neutral' | 'warning' | 'danger'

export function plainLine(output: string): string {
  return output
    .replace(/\x1b\[[0-?]*[ -/]*[@-~]/g, '')
    .replace(/\r/g, '')
    .split('\n')
    .map((line) => line.trim())
    .find(Boolean) ?? ''
}

export function shorten(text: string, limit = 100): string {
  const characters = Array.from(text)
  return characters.length <= limit ? text : `${characters.slice(0, limit - 1).join('').trimEnd()}…`
}

export function statusTone(line: string, nearLimit: boolean, deadSubs: string[], failed = false): Tone {
  if (failed || deadSubs.length) return 'danger'
  return /\bpile: [^│]*\b[1-9]\d* waiting\)/.test(line) || nearLimit ? 'warning' : 'neutral'
}
