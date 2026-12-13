from pathlib import Path
import subprocess,sys,os
tmp = Path(sys.argv[1])
with subprocess.Popen([tmp/"control"],stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.DEVNULL) as c:
    control = c.stdout.readline().decode().strip()
    assert control.startswith("http://127.0.0.1:")
    try:
        prefix = ["xcrun","simctl","spawn",os.environ["SIM_DEVICE"]] if os.getenv("SIM_DEVICE") else []
        result = subprocess.run(prefix+[tmp/"probe",control,str(tmp)],timeout=60,stderr=subprocess.PIPE)
        if result.returncode: print([line[:140] for line in result.stderr.decode(errors="replace").splitlines() if "Fatal error" in line or "Precondition failed" in line]); sys.exit("Network probe failed, exit "+str(result.returncode))
    finally:
        c.stdin.close()
