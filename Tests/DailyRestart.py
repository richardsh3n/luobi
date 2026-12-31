"""Interrupt our own hidden test process only after an isolated autosave."""
import os, subprocess, sys, time
exe, folder = sys.argv[1:]
assert os.environ["CFFIXED_USER_HOME"] == folder + "/home"
for phase in ("edit", "restore"):
    with open(folder+"/"+phase+".log", "w+") as log:
        p=subprocess.Popen([exe,"--shots",folder],env=dict(os.environ,LUOBI_DAILY_PHASE=phase),stdout=log,stderr=subprocess.STDOUT)
        try:
            if phase=="edit":
                until=time.monotonic()+50
                while p.poll() is None and time.monotonic()<until:
                    with open(log.name) as output:
                        if "READY_FOR_INTERRUPTION" in output.read():
                            p.kill()
                            break
                    time.sleep(.1)
                assert p.wait(timeout=3)==-9
            else:
                assert p.wait(timeout=50)==0
        finally:
            if p.poll() is None:
                p.kill()
                p.wait()
            log.seek(0)
            print(log.read(),flush=True)
