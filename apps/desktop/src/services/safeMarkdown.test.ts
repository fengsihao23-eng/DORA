import { describe, expect, it } from 'vitest';

import { escapeHtml, formatInlineMarkdown } from './safeMarkdown';

describe('safeMarkdown', () => {
  it('escapes raw HTML before applying inline markdown', () => {
    expect(formatInlineMarkdown('**<img src=x onerror=alert(1)>**')).toContain(
      '<strong>&lt;img src=x onerror=alert(1)&gt;</strong>',
    );
  });

  it('escapes quotes and ampersands', () => {
    expect(escapeHtml(`Tom & "Jerry" <tag> 'x'`)).toBe(
      'Tom &amp; &quot;Jerry&quot; &lt;tag&gt; &#39;x&#39;',
    );
  });

  it('keeps only generated strong, code, and wikilink tags', () => {
    const html = formatInlineMarkdown('**bold** `code` [[page]]', {
      strongClass: 'font-bold',
      wikiLinkClass: 'wiki',
    });
    expect(html).toContain('<strong class="font-bold">bold</strong>');
    expect(html).toContain('<code class="');
    expect(html).toContain('<span class="wiki">[[ page ]]</span>');
  });
});
