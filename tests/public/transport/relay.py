"""Host side of the disposable lab's serial channel. No listening network port."""
import ipaddress, os, re, sys, socket, threading, base64, time
from pathlib import Path
import queue
if os.name != 'nt' or len(sys.argv) != 4 or not re.fullmatch('[0-9a-f]{16}', sys.argv[3]):
 raise SystemExit("Usage on Windows: relay.py <local-v4> <local-v6> <16-hex-trial-id>")
for version, address in zip((4, 6), sys.argv[1:3]):
 ip = ipaddress.ip_address(address)
 if ip.version != version or ip.is_unspecified or ip.is_multicast or ip.is_loopback or ip.is_link_local:
  raise SystemExit("Expected two unicast addresses of the local dual-stack test interface.")
log=open(Path(__file__).parent/'transport.log','a',buffering=1)
def trace(*msg):print(time.strftime('%H:%M:%S'),*msg,file=log,flush=True)
f=None
for _ in range(300):
 try:
  f=open(r'\\.\pipe\ckspub_'+sys.argv[3],'r+b',buffering=0)
  break
 except OSError:time.sleep(.2)
if f is None:raise RuntimeError("no witness")
trace('attached')
import ctypes,msvcrt
handle=ctypes.c_void_p(msvcrt.get_osfhandle(f.fileno()))
available=ctypes.c_ulong()
peek=ctypes.windll.kernel32.PeekNamedPipe
lock=threading.Lock()
def send(i,b):
 with lock:
  for j in range(0,max(1,len(b)),300):
   f.write(str(i).encode()+b':'+base64.b64encode(b[j:j+300])+b'\n')
   time.sleep(.002)
pool={}
def conn(i,m,q):
 try:
  if m=='S':
   req=q.get(timeout=6)
   if len(req)!=20 or req[:8]!=b'\0\1\0\0!\x12\xa4B':return
   with socket.socket(socket.AF_INET,socket.SOCK_DGRAM) as s:
    s.bind((sys.argv[1],0));s.settimeout(6)
    s.connect(('162.159.207.0',3478));s.send(req);res=s.recv(512)
    if res[8:20]==req[8:20]:send(i,res);trace('STUN reply',i)
   return
  if m not in ['4','6']:return
  v=m=='6'
  with socket.socket(socket.AF_INET6 if v else socket.AF_INET,socket.SOCK_STREAM) as s:
   s.settimeout(9);s.bind((sys.argv[2 if v else 1],0));s.connect(('2606:4700::6810:7c60' if v else '104.16.124.96',443))
   trace('TLS socket',i,m)
   def tee():
    try:
     while True:
      b=q.get(timeout=20)
      if not b:break
      s.sendall(b)
    except (OSError,queue.Empty):pass
    try:s.shutdown(socket.SHUT_WR)
    except OSError:pass
   threading.Thread(target=tee,daemon=True).start()
   while True:
    b=s.recv(2048)
    if not b:break
    trace("received",i,len(b));send(i,b)
 except Exception as e:trace(i,type(e).__name__)
 finally:
  pool.pop(i,None);send(i,b'')
# Consume only two fixed trial events from the detached guest's serial file.
# No wall-clock correlation and no inbound IP channel to the probe.
guest=Path(__file__).parent/'guest.log'
import json
stage=0
offset=0
next_read=0
pending=b''
while True:
 if stage<2 and time.monotonic()>=next_read:
  next_read=time.monotonic()+.15
  try:
   with guest.open('rb') as g:
    g.seek(offset)
    for row in g:
     if not row.endswith(b'\n'):break
     offset+=len(row)
     try:r=json.loads(row)
     except (ValueError,UnicodeError):continue
     if stage<2 and r.get('trial')==sys.argv[3] and r.get('op')==('boot-armed','boot-sealed')[stage]:
      with lock:f.write(('0:'+('B','E')[stage]+sys.argv[3]+'\n').encode('ascii'))
      stage+=1
      trace('boot boundary',stage)
  except FileNotFoundError:pass
 if not peek(handle,None,0,None,ctypes.byref(available),None):break
 if not available.value:
  time.sleep(.001)
  continue
 b=f.read(min(4096,available.value))
 if not b:break
 pending+=b
 if len(pending)>5000:pending=b''
 while b'\n' in pending:
  k,pending=pending.split(b'\n',1)
  try:
   k,d=k.split(b':',1);i=int(k)
   if d.startswith(b'#') and len(d)==2 and i not in pool and len(pool)<24:
    q=pool[i]=queue.Queue(120)
    threading.Thread(target=conn,args=(i,d[1:].decode(),q),daemon=True).start()
   elif i in pool:pool[i].put_nowait(base64.b64decode(d,validate=True))
  except Exception as e:trace('frame',type(e).__name__)
