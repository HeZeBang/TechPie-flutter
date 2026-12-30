// Integration tests use a throwaway JKS, never a developer/production key.
import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import crypto from 'node:crypto';
import { spawnSync } from 'node:child_process';
import { createRequire } from 'node:module';
import { root } from './page-fixture.mjs';
import { signRelease } from './sign-release.mjs';
const { verifyRpk } = createRequire(import.meta.url)('./verify_rpk.cjs');
test('Android alias production path: same cert, full RPK verification, mismatch/tamper rejection and cleanup', async () => {
  const temp=fs.mkdtempSync(path.join(os.tmpdir(),'techpie-rpk-test-'));
  const env={...process.env, ANDROID_KEYSTORE_PATH:path.join(temp,'test.jks'), ANDROID_KEYSTORE_PASSWORD:crypto.randomBytes(16).toString('hex'), ANDROID_KEY_PASSWORD:crypto.randomBytes(16).toString('hex'), ANDROID_KEY_ALIAS:'rpk-test-only', RUNNER_TEMP:temp};
  const run=(bin,args)=>{const r=spawnSync(bin,args,{env,encoding:'utf8'});assert.equal(r.status,0,r.stderr);return r.stdout;};
  try {
    run('keytool',['-genkeypair','-noprompt','-keystore',env.ANDROID_KEYSTORE_PATH,'-storetype','JKS','-storepass:env','ANDROID_KEYSTORE_PASSWORD','-keypass:env','ANDROID_KEY_PASSWORD','-alias',env.ANDROID_KEY_ALIAS,'-keyalg','RSA','-keysize','2048','-validity','2','-dname','CN=Throwaway RPK test']);
    const pem=run('keytool',['-exportcert','-rfc','-keystore',env.ANDROID_KEYSTORE_PATH,'-storepass:env','ANDROID_KEYSTORE_PASSWORD','-alias',env.ANDROID_KEY_ALIAS]);
    const cert=new crypto.X509Certificate(pem); env.EXPECTED_CERT_SHA256=crypto.createHash('sha256').update(cert.raw).digest('hex');
    const summary=await signRelease(env); assert.equal(summary.certificateSha256,env.EXPECTED_CERT_SHA256);
    assert.equal(summary.package,'club.geekpie.techpie'); assert.equal(summary.outerRsaVerified,true); assert.equal(summary.metadataRsaVerified,true);
    assert.equal(fs.existsSync(path.join(root,'sign')),false);
    assert.equal(fs.readdirSync(temp).filter(x=>x.startsWith('techpie-rpk-')).length,0);
    const rpk=fs.readFileSync(path.join(root,'dist',summary.package+'.release.'+summary.versionName+'.rpk'));
    for(const pos of [32,Math.floor(rpk.length/2),rpk.length-8]) {const broken=Buffer.from(rpk);broken[pos]^=1;await assert.rejects(()=>verifyRpk(broken,pem));}
    await assert.rejects(()=>signRelease({...env,EXPECTED_CERT_SHA256:'0'.repeat(64)}),/certificate does not match/);
    assert.equal(fs.existsSync(path.join(root,'sign')),false);
    const bin=path.join(temp,'bin');fs.mkdirSync(bin);fs.writeFileSync(path.join(bin,'npm'),'#!/bin/sh\nexit 9\n',{mode:0o700});
    await assert.rejects(()=>signRelease({...env,PATH:bin+path.delimiter+env.PATH}),/npm failed/);
    assert.equal(fs.existsSync(path.join(root,'sign')),false);
    assert.equal(fs.readdirSync(temp).filter(x=>x.startsWith('techpie-rpk-')).length,0);
  } finally {fs.rmSync(temp,{recursive:true,force:true});}
});
