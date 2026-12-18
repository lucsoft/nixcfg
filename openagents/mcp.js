#!/usr/bin/env node
// openagents-mcp: `openagents mcp-server` for the workspace this device is
// paired with (`agn device connect <code>`). The pairing in
// ~/.openagents/node.json carries the workspace id and its machine token, the
// same X-Workspace-Token the MCP server sends, so the MCP config holds no
// secret. OPENAGENTS_WORKSPACE picks a pairing by slug or id when there are
// several; otherwise the newest one wins.
'use strict';
const fs = require('fs');
const os = require('os');
const path = require('path');

const file = path.join(os.homedir(), '.openagents', 'node.json');
let node;
try {
  node = JSON.parse(fs.readFileSync(file, 'utf-8'));
} catch (e) {
  console.error(`openagents-mcp: cannot read ${file} (${e.message}); pair first: agn device connect <code>`);
  process.exit(1);
}
const pairings = node.pairings && node.pairings.length ? node.pairings : (node.workspace_id ? [node] : []);
const want = process.env.OPENAGENTS_WORKSPACE;
const p = want ? pairings.find((x) => x.workspace_slug === want || x.workspace_id === want) : pairings[0];
if (!p || !p.workspace_id || !p.token) {
  console.error(`openagents-mcp: no pairing${want ? ` for '${want}'` : ''} in ${file}; run: agn device connect <code>`);
  process.exit(1);
}

process.env.OA_WORKSPACE_TOKEN = p.token;
// The token is only good on the server that issued it.
if (p.endpoint) process.env.OPENAGENTS_ENDPOINT = p.endpoint;
process.argv = [process.argv[0], process.argv[1], 'mcp-server', '--workspace-id', p.workspace_id, ...process.argv.slice(2)];
require(process.env.OPENAGENTS_CLI);
