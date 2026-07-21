const DEFAULT_CODE_CLASS =
  'bg-neutral-200/60 dark:bg-neutral-800 text-on-surface px-1 py-0.5 rounded font-mono text-[11px] border border-outline-variant/20 mx-0.5';

export function escapeHtml(value: string): string {
  return value
    .replace(/&/g, '&amp;')
    .replace(/</g, '&lt;')
    .replace(/>/g, '&gt;')
    .replace(/"/g, '&quot;')
    .replace(/'/g, '&#39;');
}

export function formatInlineMarkdown(
  value: string,
  options: {
    strongClass?: string;
    codeClass?: string;
    wikiLinkClass?: string;
  } = {},
): string {
  const strongAttr = options.strongClass ? ` class="${options.strongClass}"` : '';
  const codeClass = options.codeClass ?? DEFAULT_CODE_CLASS;
  let html = escapeHtml(value);
  html = html.replace(/\*\*(.*?)\*\*/g, `<strong${strongAttr}>$1</strong>`);
  html = html.replace(/`([^`]+)`/g, `<code class="${codeClass}">$1</code>`);
  if (options.wikiLinkClass) {
    html = html.replace(/\[\[(.*?)\]\]/g, `<span class="${options.wikiLinkClass}">[[ $1 ]]</span>`);
  }
  return html;
}
