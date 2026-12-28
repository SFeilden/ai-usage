#!/usr/bin/python3
"""Billing-only ACP client. Authentication stays inside xAI's signed CLI.

No credential files, browser storage, model prompts or workspace sessions are read
or created by this reader. Only initialize, auth/info and billing are requested.
"""
import datetime

import json
import math
import os
from pathlib import Path
import select

import subprocess
import sys
import time

class ReaderError(Exception):
    def __init__(self, reason): self.reason = reason

def identity(info):
    if not isinstance(info,dict) or not isinstance(info.get('email'),str) or not info['email'].strip():
        raise ReaderError('authentication')
    principal=info.get('principalType')
    if principal is not None and (not isinstance(principal,str) or principal.casefold() not in ('user','personal')):
        raise ReaderError('incompatible')
    return (info['email'].strip().lower(),info.get('principalId'),info.get('methodId'))

def timestamp(text):
    if not isinstance(text,str) or len(text)>60: raise ReaderError('incompatible')
    try:
        date=datetime.datetime.fromisoformat(text.replace('Z','+00:00'))
        if date.tzinfo is None:raise ValueError()
        return date.timestamp()
    except (ValueError,OverflowError):raise ReaderError('incompatible')

def normalize(info_before,billing,info_after,now=None):
    now=time.time() if now is None else now
    account=identity(info_before)
    if identity(info_after)!=account:raise ReaderError('authentication')
    config=billing.get('config') if isinstance(billing,dict) else None
    if not isinstance(config,dict) or config.get('isUnifiedBillingUser') is not True:
        raise ReaderError('incompatible')
    used=config.get('creditUsagePercent')
    if isinstance(used,bool) or not isinstance(used,(float,int)) or not math.isfinite(used) or not 0<=used<=100:
        raise ReaderError('incompatible')
    period=config.get('currentPeriod')
    if not isinstance(period,dict) or period.get('type')!='USAGE_PERIOD_TYPE_WEEKLY':raise ReaderError('incompatible')
    start,end=timestamp(period.get('start')),timestamp(period.get('end'))
    if not (start<=now+60 and end>now and abs(end-start-604800)<=60):raise ReaderError('incompatible')
    return {'provider':'grok','source':'official-cli','usedPercent':used,
            'periodStart':start,'resetsAt':end,'observedAt':now,'windowMinutes':10080,'unified':True}

class BillingRPC:
    def __init__(self,binary,work):
        environment={k:v for k,v in os.environ.items() if k in ('HOME','USER','LOGNAME','TMPDIR','LANG')}
        environment.update(PATH='/usr/bin:/bin:/usr/sbin:/sbin',NO_COLOR='1')
        self.child=subprocess.Popen([str(binary),'--cwd',str(work),'--no-subagents',
            '--disable-web-search','--tools','','agent','--no-leader','stdio'],
            stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.PIPE,
            cwd=work,env=environment)
        self.buffer=bytearray();self.total=0;self.error_bytes=0;self.next_id=0

    def send(self,message):
        data=(json.dumps(message,separators=(',',':'))+'\n').encode()
        try:self.child.stdin.write(data);self.child.stdin.flush()
        except (OSError,BrokenPipeError):raise ReaderError('unavailable')

    def request(self,method,params):
        self.next_id+=1;target=self.next_id
        self.send({'jsonrpc':'2.0','id':target,'method':method,'params':params})
        deadline=time.monotonic()+20
        while time.monotonic()<deadline:
            while b'\n' in self.buffer:
                line,_,rest=self.buffer.partition(b'\n');self.buffer=bytearray(rest)
                try:message=json.loads(line)
                except (ValueError,UnicodeError):continue
                if not isinstance(message,dict):continue
                # Refuse any request for client files, terminals or other capabilities.
                if 'method' in message and 'id' in message:
                    self.send({'jsonrpc':'2.0','id':message['id'],'error':{'code':-32601,'message':'Not supported'}})
                    continue
                if message.get('id')!=target:continue
                if 'error' in message:
                    details=json.dumps(message['error']).lower()
                    auth=any(text in details for text in ['authentication required','grok login','unauthorized','not authenticated'])
                    raise ReaderError('authentication' if auth else 'unavailable')
                if not isinstance(message.get('result'),dict):raise ReaderError('incompatible')
                return message['result']
            ready,_,_=select.select([self.child.stdout,self.child.stderr],[],[],.25)
            for stream in ready:
                chunk=os.read(stream.fileno(),8192)
                if not chunk:
                    if stream is self.child.stdout:raise ReaderError('unavailable')
                    continue
                if stream is self.child.stderr:
                    self.error_bytes+=len(chunk)
                    if self.error_bytes>1048576:raise ReaderError('unavailable')
                else:
                    self.total+=len(chunk);self.buffer.extend(chunk)
                    if self.total>1048576:raise ReaderError('incompatible')
        raise ReaderError('timeout')

    def close(self):
        try:self.child.stdin.close()
        except OSError:pass
        if self.child.poll() is None:self.child.terminate()
        try:self.child.wait(timeout=1)
        except subprocess.TimeoutExpired:self.child.kill();self.child.wait()
        self.child.stdout.close()
        self.child.stderr.close()

def main():
    binary=Path(sys.argv[1])
    if not binary.is_file() or not os.access(binary,os.X_OK):raise ReaderError('missingExecutable')
    work=Path.home()/'Library/Application Support/AI Usage/Reader'
    work.mkdir(parents=True,exist_ok=True,mode=0o700)
    rpc=BillingRPC(binary,work)
    try:
        rpc.request('initialize',{'protocolVersion':1,'clientCapabilities':{
            'fs':{'readTextFile':False,'writeTextFile':False},'terminal':False}})
        before=rpc.request('_x.ai/auth/info',{});identity(before)
        billing=rpc.request('_x.ai/billing',{})
        after=rpc.request('_x.ai/auth/info',{})
        return normalize(before,billing,after)
    finally:rpc.close()

if __name__=='__main__':
    try:result=main()
    except ReaderError as error:result={'error':error.reason}
    except Exception:result={'error':'unavailable'}
    print(json.dumps(result,allow_nan=False,separators=(',',':')),flush=True)
