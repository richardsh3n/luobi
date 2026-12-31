"""Exercise the compiled app's real POSIX transport with a disposable OS pseudoterminal."""
import os, pty, re, select, subprocess, sys, time
master, slave=pty.openpty()
stopping=sys.argv[2:]==["--stop"]
reset=False
polls=0
proc=subprocess.Popen([sys.argv[1], os.ttyname(slave),*sys.argv[2:]],stdin=subprocess.DEVNULL)
x=y=z=0.0
held=False
end=time.monotonic()+24
lines=0
def reply(s):
    data=(s+'\r\n').encode()
    os.write(master,data[:2]);os.write(master,data[2:])
buf=''
try:
    while proc.poll() is None:
        if time.monotonic()>end:raise TimeoutError("serial test")
        if not select.select([master],[],[],.2)[0]:continue
        for c in os.read(master,4096).decode():
            if reset:
                assert c=='?',repr(c)
                polls+=1
                reply('<Alarm|MPos:0,0,0>')
            elif c=='?':reply(f'<{"Hold:0" if held else "Idle"}|MPos:{x},{y},{z}|FS:0,0|WCO:0,0,0|Ov:100,100,100>')
            elif c=='!':held=True
            elif c=='~':held=False
            elif c=='\x18':
                assert stopping and held and lines==3
                reset=True
                reply('<Idle|MPos:0,0,0>');reply('<Idle|MPos:0,0,0>')
                reply("Grbl 1.1h ['$' for help]")
            elif c=='\n':
                cmd=buf.strip();buf='';lines+=1
                if cmd=='$I':
                    reply('[VER:1.1h.20190825:pty]')
                    reply('[OPT:V,15,128]')
                elif cmd=='$$':
                    for r in ('$13=0','$20=0','$22=0','$23=0','$30=1000','$31=0','$32=0','$130=300','$131=400','$132=10'):reply(r)
                elif cmd.startswith(('G53 G1 ','$J=')):
                    for axis,n in re.findall(r'([XYZ])([0-9.-]+)',cmd):
                        n=float(n);rel=cmd.startswith('$J=')
                        if axis=='X':x=(x if rel else 0)+n
                        elif axis=='Y':y=(y if rel else 0)+n
                        else:z=(z if rel else 0)+n
                    assert -.01<=x<=210.1 and -297<=y<=0.001 and -.81<=z<=0.01
                else: assert cmd.startswith(('G4 P','G21 G90 G94')),cmd
                reply('ok')
            else:buf+=c
    assert proc.returncode==0
    if stopping:
        assert reset and polls>=2 and lines==3 and x==y==z==0
        print('PASS PTY stop: hold, reset, stale Idle ignored, verified Alarm with no further motion')
    else:
        assert lines>200 and abs(x-.1)<.001 and y==z==0
        print('PASS PTY',lines,'command lines, split CRLF read, return to origin')
finally:
    if proc.poll() is None: proc.kill()
    os.close(master);os.close(slave)
