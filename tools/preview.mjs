#!/usr/bin/env node
// A local-only, dependency-free studio server. Not part of the desktop runtime.
import http from 'node:http';
import { readFile, realpath, stat } from 'node:fs/promises';
import { dirname, extname, resolve, sep } from 'node:path';
import { fileURLToPath } from 'node:url';

const built=process.argv.includes('--dist');
const baseArg=process.argv.find(arg=>arg.startsWith('--base='));
const base=baseArg?baseArg.slice(7).replace(/\/$/,''):'';
if(base&&!/^\/[a-z0-9_-]+(?:\/[a-z0-9_-]+)*$/i.test(base))throw new Error('Use a simple /path prefix for --base');
const root = await realpath(resolve(dirname(fileURLToPath(import.meta.url)),built?'../dist':'../uebersicht-widgets'));
const port = Number(process.env.PORT || (built?4174:4173));
const mime = {'.html':'text/html; charset=utf-8','.css':'text/css; charset=utf-8','.js':'text/javascript; charset=utf-8','.png':'image/png','.gif':'image/gif','.svg':'image/svg+xml'};
const server = http.createServer(async (req,res) => {
  try {
    if (!['GET','HEAD'].includes(req.method)) {res.writeHead(405,{'Allow':'GET, HEAD'});res.end();return;}
    const url = new URL(req.url,'http://127.0.0.1');
    let path = decodeURIComponent(url.pathname);
    if(base) {
      if(path===base){res.writeHead(302,{'Location':base+'/'+url.search});res.end();return;}
      if(!path.startsWith(base+'/')){res.writeHead(404);res.end('Not found');return;}
      path=path.slice(base.length);
    }
    if (path === '/' && !built) {
      res.writeHead(302,{'Location':base+'/lib/companion/index.html'+url.search});
      res.end();
      return;
    }
    if(path==='/')path='/index.html';
    const target = await realpath(resolve(root,'.'+path));
    if (!target.startsWith(root+sep) || !(await stat(target)).isFile()) {res.writeHead(403);res.end('Not allowed');return;}
    const data = await readFile(target);
    res.writeHead(200,{'Content-Type':mime[extname(target)]||'application/octet-stream','Cache-Control':'no-cache','X-Content-Type-Options':'nosniff'});
    res.end(req.method === 'HEAD' ? undefined : data);
  } catch(error) {res.writeHead(error.code === 'ENOENT' ? 404 : 400);res.end('Not found');}
});
server.listen(port,'127.0.0.1',()=>{
  const boundPort = server.address().port;
  console.log(`Nekomaci ${built?'built site':'studio'} → http://127.0.0.1:${boundPort}${base}/\nDesktop preview → http://127.0.0.1:${boundPort}${base}/?widget\nPress Ctrl+C to stop.`);
});
server.on('error',error=>{console.error(error.message);process.exitCode=1;});
