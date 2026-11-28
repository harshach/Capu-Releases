import os
import subprocess
import sys
import time

for attempt in range(135):
    proc=subprocess.run(["gh","run","download",os.environ["GITHUB_RUN_ID"],"-R",os.environ["GITHUB_REPOSITORY"],
                         "-n",sys.argv[1]+"-"+os.environ["GITHUB_RUN_ATTEMPT"],"-D",os.environ["RUNNER_TEMP"]],
                        stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
    if proc.returncode==0: break
    time.sleep(3)
else:
    raise TimeoutError("The other runner did not publish "+sys.argv[1])
