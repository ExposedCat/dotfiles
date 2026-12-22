#!/usr/bin/env node
import fs from "node:fs";
import path from "node:path";
import os from "node:os";
import { createRequire } from "node:module";
import { execFileSync } from "node:child_process";

const DATA_DIR = path.join(
  process.env.XDG_DATA_HOME || path.join(os.homedir(), ".local", "share"),
  "telegram-agent"
);
const SESSION_PATH = path.join(DATA_DIR, "session.json");
const PENDING_PATH = path.join(DATA_DIR, "pending-auth.json");

const DEFAULT_API_ID = 2040;
const DEFAULT_API_HASH = "b18441a1ff607e10a989891a5462e627";

function ensureTelegramLib() {
  fs.mkdirSync(DATA_DIR, { recursive: true, mode: 0o700 });
  const pkgJson = path.join(DATA_DIR, "package.json");
  const modDir = path.join(DATA_DIR, "node_modules", "telegram");
  if (!fs.existsSync(pkgJson)) {
    fs.writeFileSync(
      pkgJson,
      JSON.stringify({ name: "telegram-agent-runtime", private: true }, null, 2) + "\n",
      { mode: 0o600 }
    );
  }
  if (!fs.existsSync(modDir)) {
    execFileSync("npm", ["install", "--no-audit", "--no-fund", "telegram"], {
      cwd: DATA_DIR,
      stdio: ["ignore", "ignore", "pipe"],
    });
  }
  const req = createRequire(pkgJson);
  const telegram = req("telegram");
  const sessions = req("telegram/sessions");
  const password = req("telegram/Password");
  const logger = req("telegram/extensions/Logger");
  return { ...telegram, ...sessions, ...password, ...logger };
}

function readSecretFile(filePath) {
  if (!filePath) return "";
  return fs.readFileSync(filePath, "utf8").trim();
}

function writePrivateJson(filePath, data) {
  fs.mkdirSync(path.dirname(filePath), { recursive: true, mode: 0o700 });
  fs.writeFileSync(filePath, JSON.stringify(data, null, 2) + "\n", { mode: 0o600 });
  fs.chmodSync(filePath, 0o600);
}

function parseArgs(argv) {
  const args = { _: [] };
  for (let i = 0; i < argv.length; i++) {
    const a = argv[i];
    if (a.startsWith("--")) {
      const key = a.slice(2);
      const next = argv[i + 1];
      if (next !== undefined && !next.startsWith("--")) {
        args[key] = next;
        i++;
      } else {
        args[key] = true;
      }
    } else {
      args._.push(a);
    }
  }
  return args;
}

function loadSessionData() {
  if (!fs.existsSync(SESSION_PATH)) {
    throw new Error(`No Telegram session found at ${SESSION_PATH}`);
  }
  return JSON.parse(fs.readFileSync(SESSION_PATH, "utf8"));
}

async function connectClient(lib, apiId, apiHash, sessionString) {
  const client = new lib.TelegramClient(
    new lib.StringSession(sessionString || ""),
    Number(apiId),
    String(apiHash),
    {
      connectionRetries: 5,
      deviceModel: "Linux Desktop",
      systemVersion: "Fedora Linux",
      appVersion: "1.0.0",
      baseLogger: new lib.Logger("none"),
    }
  );
  await client.connect();
  return client;
}

async function cmdAuthSendCode(lib, args) {
  const phone = args["phone-file"]
    ? readSecretFile(args["phone-file"])
    : String(args.phone || "").trim();
  if (!phone) throw new Error("Missing --phone-file or --phone");

  const rawApiId = args["api-id-file"]
    ? readSecretFile(args["api-id-file"])
    : String(args["api-id"] || "").trim();
  const rawApiHash = args["api-hash-file"]
    ? readSecretFile(args["api-hash-file"])
    : String(args["api-hash"] || "").trim();

  const apiId = rawApiId ? Number(rawApiId) : DEFAULT_API_ID;
  const apiHash = rawApiHash || DEFAULT_API_HASH;
  if (!Number.isInteger(apiId) || apiId <= 0 || !apiHash) {
    throw new Error("Invalid api_id or api_hash");
  }

  const client = await connectClient(lib, apiId, apiHash, "");
  try {
    const result = await client.invoke(
      new lib.Api.auth.SendCode({
        phoneNumber: phone,
        apiId,
        apiHash,
        settings: new lib.Api.CodeSettings({}),
      })
    );
    writePrivateJson(PENDING_PATH, {
      phone,
      apiId,
      apiHash,
      phoneCodeHash: result.phoneCodeHash,
      tempSession: client.session.save(),
      createdAt: new Date().toISOString(),
    });
    console.log(
      JSON.stringify({
        ok: true,
        codeType: result.type?.className || "unknown",
        nextType: result.nextType?.className || null,
        timeout: result.timeout || null,
        usingCustomApi: Boolean(rawApiId && rawApiHash),
      })
    );
  } finally {
    await client.disconnect();
  }
}

async function cmdAuthSignIn(lib, args) {
  if (!fs.existsSync(PENDING_PATH)) {
    throw new Error(`No pending auth state at ${PENDING_PATH}. Run auth-send-code first.`);
  }
  const pending = JSON.parse(fs.readFileSync(PENDING_PATH, "utf8"));
  const code = args["code-file"]
    ? readSecretFile(args["code-file"])
    : String(args.code || "").trim();
  const password = args["password-file"]
    ? readSecretFile(args["password-file"])
    : String(args.password || "").trim();
  if (!code) throw new Error("Missing --code-file or --code");

  const client = await connectClient(lib, pending.apiId, pending.apiHash, pending.tempSession);
  try {
    let auth;
    try {
      auth = await client.invoke(
        new lib.Api.auth.SignIn({
          phoneNumber: pending.phone,
          phoneCodeHash: pending.phoneCodeHash,
          phoneCode: code,
        })
      );
    } catch (err) {
      if (err?.errorMessage === "SESSION_PASSWORD_NEEDED") {
        if (!password) {
          throw new Error("SESSION_PASSWORD_NEEDED: 2FA cloud password required");
        }
        const pwdInfo = await client.invoke(new lib.Api.account.GetPassword());
        const pwdCheck = await lib.computeCheck(pwdInfo, password);
        auth = await client.invoke(new lib.Api.auth.CheckPassword({ password: pwdCheck }));
      } else {
        throw err;
      }
    }

    const me = await client.getMe();
    const sessionString = client.session.save();
    writePrivateJson(SESSION_PATH, {
      apiId: pending.apiId,
      apiHash: pending.apiHash,
      session: sessionString,
      userId: String(me.id),
      username: me.username || null,
      firstName: me.firstName || null,
      lastName: me.lastName || null,
      createdAt: new Date().toISOString(),
    });
    fs.rmSync(PENDING_PATH, { force: true });
    console.log(
      JSON.stringify({
        ok: true,
        sessionPath: SESSION_PATH,
        userId: String(me.id),
        username: me.username || null,
        firstName: me.firstName || null,
        lastName: me.lastName || null,
        authClass: auth?.className || null,
      })
    );
  } finally {
    await client.disconnect();
  }
}

async function withSession(lib, fn) {
  const data = loadSessionData();
  const client = await connectClient(lib, data.apiId, data.apiHash, data.session);
  try {
    return await fn(client, data);
  } finally {
    await client.disconnect();
  }
}

function serializeMessage(m, chatTitle = null) {
  const media = m.media ? m.media.className : null;
  let geo = null;
  if (m.geo && typeof m.geo.lat === "number") {
    geo = { lat: m.geo.lat, long: m.geo.long };
  } else if (m.media?.geo && typeof m.media.geo.lat === "number") {
    geo = {
      lat: m.media.geo.lat,
      long: m.media.geo.long,
      title: m.media.title || null,
      address: m.media.address || null,
    };
  }
  return {
    id: m.id,
    date: m.date ? new Date(m.date * 1000).toISOString() : null,
    timestamp: m.date || null,
    out: Boolean(m.out),
    senderId: m.senderId ? String(m.senderId) : null,
    chatId: m.chatId ? String(m.chatId) : null,
    chatTitle,
    text: m.message || "",
    media,
    geo,
    fileName: m.file?.name || null,
  };
}

async function cmdWhoami(lib) {
  await withSession(lib, async (client) => {
    const me = await client.getMe();
    console.log(
      JSON.stringify({
        id: String(me.id),
        username: me.username || null,
        firstName: me.firstName || null,
        lastName: me.lastName || null,
        phone: me.phone ? `+${me.phone}` : null,
      })
    );
  });
}

async function cmdDialogs(lib, args) {
  const limit = Number(args.limit || 100);
  await withSession(lib, async (client) => {
    const dialogs = await client.getDialogs({ limit });
    const out = dialogs.map((d) => ({
      id: d.id ? String(d.id) : null,
      name: d.name || d.title || "",
      username: d.entity?.username || null,
      isUser: Boolean(d.isUser),
      isGroup: Boolean(d.isGroup),
      isChannel: Boolean(d.isChannel),
      unreadCount: d.unreadCount || 0,
      lastDate: d.date ? new Date(d.date * 1000).toISOString() : null,
    }));
    console.log(JSON.stringify(out, null, 2));
  });
}

async function cmdHistory(lib, args) {
  const peer = args.peer || "me";
  const limit = Number(args.limit || 100);
  const sinceTs = args.since ? Math.floor(Date.parse(args.since) / 1000) : 0;
  const untilTs = args.until ? Math.floor(Date.parse(args.until) / 1000) : 0;
  const query = args.query ? String(args.query) : undefined;

  await withSession(lib, async (client) => {
    const entity = peer === "me" ? "me" : await client.getEntity(isNaN(Number(peer)) ? peer : Number(peer));
    const title = entity?.title || [entity?.firstName, entity?.lastName].filter(Boolean).join(" ") || String(peer);
    const iterOpts = { limit };
    if (query) iterOpts.search = query;
    if (untilTs) iterOpts.offsetDate = untilTs;
    const out = [];
    for await (const m of client.iterMessages(entity, iterOpts)) {
      if (sinceTs && m.date && m.date < sinceTs) break;
      out.push(serializeMessage(m, title));
    }
    console.log(JSON.stringify(out, null, 2));
  });
}

async function cmdSearch(lib, args) {
  const query = String(args.query || "");
  if (!query) throw new Error("Missing --query");
  const limit = Number(args.limit || 100);
  const sinceTs = args.since ? Math.floor(Date.parse(args.since) / 1000) : 0;
  const peer = args.peer ? String(args.peer) : null;

  await withSession(lib, async (client) => {
    const out = [];
    if (peer) {
      const entity = peer === "me" ? "me" : await client.getEntity(isNaN(Number(peer)) ? peer : Number(peer));
      const title = entity?.title || [entity?.firstName, entity?.lastName].filter(Boolean).join(" ") || String(peer);
      for await (const m of client.iterMessages(entity, { search: query, limit })) {
        if (sinceTs && m.date && m.date < sinceTs) break;
        out.push(serializeMessage(m, title));
      }
    } else {
      for await (const m of client.iterMessages(undefined, { search: query, limit })) {
        if (sinceTs && m.date && m.date < sinceTs) break;
        let title = null;
        try {
          const chat = await m.getChat();
          title = chat?.title || [chat?.firstName, chat?.lastName].filter(Boolean).join(" ") || chat?.username || null;
        } catch {}
        out.push(serializeMessage(m, title));
      }
    }
    console.log(JSON.stringify(out, null, 2));
  });
}

async function main() {
  const args = parseArgs(process.argv.slice(2));
  const cmd = args._[0];
  if (!cmd) {
    console.error("Usage: tg.mjs <auth-send-code|auth-sign-in|whoami|dialogs|history|search> [options]");
    process.exit(2);
  }
  const lib = ensureTelegramLib();
  if (cmd === "auth-send-code") return cmdAuthSendCode(lib, args);
  if (cmd === "auth-sign-in") return cmdAuthSignIn(lib, args);
  if (cmd === "whoami") return cmdWhoami(lib);
  if (cmd === "dialogs") return cmdDialogs(lib, args);
  if (cmd === "history") return cmdHistory(lib, args);
  if (cmd === "search") return cmdSearch(lib, args);
  throw new Error(`Unknown command: ${cmd}`);
}

main().catch((err) => {
  console.error(err?.errorMessage || err?.message || String(err));
  process.exit(1);
});
