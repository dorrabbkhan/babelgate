import { spawn } from "node:child_process";
import {
  chmodSync,
  mkdtempSync,
  readFileSync,
  writeFileSync,
} from "node:fs";
import { createServer, type Server } from "node:http";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { afterAll, describe, expect, it } from "vitest";

/**
 * Offline regression test for record-codex.sh's recorder transport
 * (v1.6 Task 24). Codex treats `response.completed` as the end of a
 * Responses stream even when the HTTP connection stays open: at
 * rust-v0.177.4 `codex-rs/codex-api/src/sse/responses.rs` returns from
 * `process_sse_with_treatment` immediately after sending that event,
 * and its `emits_completed_without_stream_end` regression test chains
 * the SSE bytes to `stream::pending()`. The recorder therefore cannot
 * wait for the upstream response's end or close before writing the
 * shape line: a client that drops the connection at the terminal event
 * otherwise leaves nothing recorded. The fake Codex below reproduces
 * that transport behaviour against a local stub upstream — no network,
 * no keys, no real Codex.
 */
const FAKE_CODEX_JS = `
const fs = require("node:fs");
const http = require("node:http");
const path = require("node:path");

const config = fs.readFileSync(
  path.join(process.env.CODEX_HOME, "config.toml"),
  "utf8",
);
const match = /base_url = "http:\\/\\/127\\.0\\.0\\.1:(\\d+)\\/v1"/.exec(config);
if (!match) {
  console.error("fake codex: recorder base_url not found in config.toml");
  process.exit(1);
}
let fixed = false;
const req = http.request(
  {
    host: "127.0.0.1",
    port: Number(match[1]),
    path: "/v1/responses",
    method: "POST",
    headers: { "content-type": "application/json" },
  },
  (res) => {
    let text = "";
    res.on("data", (chunk) => {
      text += chunk;
      if (!fixed && text.includes('"type":"response.completed"')) {
        fixed = true;
        fs.writeFileSync(
          "src/sum.js",
          "function sum(a, b) {\\n  return a + b;\\n}\\n\\nmodule.exports = { sum };\\n",
        );
        // Codex 0.177 drops the response at response.completed rather
        // than waiting for the HTTP body/connection to close.
        req.destroy();
      }
    });
  },
);
req.on("error", () => {});
req.end(
  JSON.stringify({
    model: "fake",
    stream: true,
    input: [
      { type: "message", role: "user", content: [{ type: "input_text", text: "hi" }] },
    ],
  }),
);
`;

const FAKE_CODEX = `#!/usr/bin/env bash
if [ "\${1:-}" = "--version" ]; then
  echo "codex-cli 0.177.4"
  exit 0
fi
node "$FAKE_CODEX_JS"
`;

describe("record-codex.sh", () => {
  let stub: Server | undefined;
  afterAll(() => stub?.close());

  it(
    "records a Responses stream when the client drops it at response.completed",
    async () => {
      const dir = mkdtempSync(join(tmpdir(), "rec-codex-"));
      const fakeBin = join(dir, "codex");
      const fakeJs = join(dir, "fake-codex.js");
      const outJsonl = join(dir, "out.jsonl");
      writeFileSync(fakeBin, FAKE_CODEX);
      writeFileSync(fakeJs, FAKE_CODEX_JS);
      chmodSync(fakeBin, 0o755);

      // A Responses-speaking stub whose terminal event precedes the
      // HTTP body's end: the pass-through relay shape record-codex.sh
      // has to measure. It carries no event: lines, matching the
      // OpenRouter Responses stream shape the recorder already covers.
      stub = createServer((req, res) => {
        req.resume();
        req.once("end", () => {
          res.writeHead(200, { "content-type": "text/event-stream" });
          res.write(
            'data: {"type":"response.created","response":{"id":"resp_fake","status":"in_progress"}}\n\n',
          );
          setTimeout(() => {
            res.write(
              'data: {"type":"response.completed","response":{"id":"resp_fake","status":"completed","output":[],"usage":{"input_tokens":1,"output_tokens":1,"total_tokens":2}}}\n\n',
            );
            setTimeout(() => res.end(), 250);
          }, 20);
        });
      });
      const port: number = await new Promise((resolve, reject) => {
        stub!.once("error", reject);
        stub!.listen(0, "127.0.0.1", () => {
          resolve((stub!.address() as { port: number }).port);
        });
      });

      // Async spawn: the stub upstream above shares this process's
      // event loop, so a blocking spawnSync would leave its requests
      // unanswered until the script exits.
      const res = await new Promise<{
        code: number | null;
        stdout: string;
        stderr: string;
      }>((resolve, reject) => {
        const child = spawn(
          "bash",
          [
            "scripts/gates/record-codex.sh",
            "--upstream",
            `http://127.0.0.1:${port}`,
          ],
          {
            timeout: 85_000,
            env: {
              ...process.env,
              CODEX_BIN: fakeBin,
              CODEX_VERSION: "0.177.4",
              FAKE_CODEX_JS: fakeJs,
              OPENROUTER_API_KEY: "dummy",
              RECORD_OUT: outJsonl,
              CODEX_TIMEOUT_S: "60",
            },
          },
        );
        let stdout = "";
        let stderr = "";
        child.stdout.on("data", (c: Buffer) => (stdout += c));
        child.stderr.on("data", (c: Buffer) => (stderr += c));
        child.once("error", reject);
        child.once("close", (code) => resolve({ code, stdout, stderr }));
      });

      expect(
        res.code,
        `script failed: ${res.code}\n${res.stdout}\n${res.stderr}`,
      ).toBe(0);

      const lines = readFileSync(outJsonl, "utf8")
        .split("\n")
        .filter((l) => l.trim() !== "");
      expect(lines.length).toBe(1);
      const post = JSON.parse(lines[0]) as {
        method: string;
        path: string;
        status: number;
        sseEvents?: Record<string, number>;
      };
      expect(post.method).toBe("POST");
      expect(post.path).toBe("/v1/responses");
      expect(post.status).toBe(200);
      expect(post.sseEvents?.["response.completed"]).toBe(1);
    },
    90_000,
  );
});
