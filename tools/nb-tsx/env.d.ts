declare const process: {
  readonly argv: readonly string[];
  readonly execPath: string;
  readonly stdout: { write(text: string): unknown };
  readonly stderr: { write(text: string): unknown };
  exit(code: number): never;
};

declare class TextDecoder {
  decode(input?: Uint8Array): string;
}

declare module "node:path" {
  export function resolve(...parts: string[]): string;
  export function dirname(path: string): string;
  export function join(...parts: string[]): string;
  export function relative(from: string, to: string): string;
  export function isAbsolute(path: string): boolean;
}

declare module "node:fs/promises" {
  export function mkdir(path: string, options: { recursive: true }): Promise<unknown>;
  export function mkdtemp(prefix: string): Promise<string>;
  export function rm(path: string, options: { recursive: true; force: true }): Promise<void>;
  export function realpath(path: string): Promise<string>;
}

declare namespace BunRuntime {
  interface Resolved {
    path: string;
    namespace?: string;
  }

  interface Loaded {
    contents: string;
    loader: "ts" | "js";
    resolveDir?: string;
  }

  interface Builder {
    onResolve(filter: { filter: RegExp; namespace?: string },
      callback: (args: { path: string; importer: string; resolveDir: string }) => Promise<Resolved | undefined> | Resolved | undefined): void;
    onLoad(filter: { filter: RegExp; namespace?: string },
      callback: (args: { path: string }) => Promise<Loaded> | Loaded): void;
  }

  interface Output {
    text(): Promise<string>;
  }

  interface SpawnResult {
    exitCode: number;
    stdout: Uint8Array;
    stderr: Uint8Array;
  }
}

declare const Bun: {
  file(path: string): { text(): Promise<string> };
  write(path: string, contents: string): Promise<number>;
  spawnSync(command: readonly string[], options?: { cwd?: string }): BunRuntime.SpawnResult;
  build(options: {
    entrypoints: string[];
    root?: string;
    tsconfig: string;
    target: "browser";
    format: "esm";
    splitting: false;
    throw: true;
    plugins: { name: string; setup(builder: BunRuntime.Builder): void }[];
  }): Promise<{ outputs: BunRuntime.Output[] }>;
};

interface ImportMeta {
  readonly dir: string;
}

declare module "node:url" {
  export function pathToFileURL(path: string): { href: string };
}
