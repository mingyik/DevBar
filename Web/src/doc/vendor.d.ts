// Narrow signatures for the APIs used here; runtime dependencies remain pinned.
declare module "markdown-it" {
  interface Token {
    type: string;
    map: [number, number] | null;
    content: string;
    info: string;
    level: number;
    nesting: -1 | 0 | 1;
  }
  type RendererRule = (
    tokens: Token[],
    index: number,
    options: unknown,
    env: unknown,
  ) => string;
  export default class MarkdownIt {
    constructor(options: {
      html: boolean;
      linkify: boolean;
      typographer: boolean;
      breaks: boolean;
    });
    use(plugin: unknown): this;
    parse(text: string, env?: Record<string, unknown>): Token[];
    render(text: string, env?: Record<string, unknown>): string;
    options: unknown;
    renderer: {
      rules: Record<string, RendererRule | undefined>;
      render(tokens: Token[], options: unknown, env?: unknown): string;
    };
    utils: { escapeHtml(text: string): string };
  }
}
declare module "markdown-it-task-lists" {
  const plugin: unknown;
  export default plugin;
}
