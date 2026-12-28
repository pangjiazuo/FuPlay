import socket,struct,subprocess,sys,json
from struct import pack,unpack
socket.setdefaulttimeout(6)
def read(s,n):
    b=b''
    while len(b)<n:
        d=s.recv(n-len(b))
        assert d
        b+=d
    return b
def send(s,c,b=b''):
    n=len(b)+16
    s.sendall(pack('<IIII',c,n,c^n,0)+b)
def receive(s,c):
    a,n,x,z=unpack('<IIII',read(s,16))
    assert (a,x,z)==(c,c^n,0)
    return read(s,n-16)
def control(c,b=b''):
    ctrl.sendall(pack('<HHI',c,len(b),123)+b)
    a,n,t=unpack('<HHI',read(ctrl,8))
    assert a==c+1 and t==0
    return read(ctrl,n)
def connect(port):
    return socket.create_connection(('127.0.0.1',port))
with socket.create_server(('127.0.0.1',10930)) as server:
    server.settimeout(8)
    for mode in ['pull','movie','push']:
        proc=subprocess.Popen(sys.argv[1:])
        try:
            s,_=server.accept()
            assert json.loads(receive(s,0x70000010))['phoneType']=='Android'
            send(s,0x70000011,b'{"status":true}')
            a,b=connect(10922),connect(10922)
            for sock,cmd in [(a,0x10000),(b,0x20000),(a,0x10010),(a,0x10690),(b,0x10430),(b,0x10450)]:
                send(sock,cmd,b'{}')
                resp=receive(sock,cmd+1)
                if cmd==0x10430: assert not json.loads(resp)['status']
            ctrl=connect(10921)
            assert control(0x30)==pack('<II',5002,1)
            assert control(0x10,pack('<HHIIIHHI',1908,672,30 if mode=='push' else 0,2,2,0,0,4194304))==pack('<IHH',2,1904,672)
            flag=int(mode=='movie')
            assert json.loads(control(0x60,json.dumps(dict(supportFunction=flag)).encode()))['supportFunction']==flag
            control(0x40)
            control(0x70)
            v=connect(10920)
            if mode!='push': v.sendall(pack('<HHI',0x72,2,1)+bytes([0,1]))
            data=read(v,unpack('<I',read(v,4))[0])
            for nal in [7,8,5]:
                assert any((u[0]&31)==nal for u in data.split(b'\0\0\1')[1:] if u)
            if flag:
                assert unpack('<Q',data[-8:])[0]>0
                assert read(v,4)==bytes(4)
            expected=b''.join(bytes([0,0,0,1,h,128]) for h in (0x67,0x68,0x65))
            assert (data[:-8] if flag else data)==expected
            if mode=='pull':
                def touch(action,x,y):
                    body=pack('<BBHH12x',1,action,x,y)
                    ctrl.sendall(pack('<HHI',0x20,len(body),0)+body)
                touch(0,500,200)
                touch(2,700,300)
                touch(1,700,300)
                touch(0,0,0)
                touch(2,1907,671)
                touch(1,1907,671)
                assert proc.wait(timeout=3)==0
                print('touch down/move/up OK')
            print(mode,len(data),'OK')
        finally:
            proc.terminate()
            proc.wait()
