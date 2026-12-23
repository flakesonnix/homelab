import socket, json, sys, time
sock_path, out = sys.argv[1], sys.argv[2]
s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
s.connect(sock_path)
f = s.makefile("rw")
print(f.readline().strip()[:120])
def cmd(c):
    f.write(json.dumps(c) + "\n"); f.flush()
    while True:
        line = f.readline()
        if not line: raise SystemExit("qmp closed")
        j = json.loads(line)
        if "return" in j or "error" in j: return j
cmd({"execute": "qmp_capabilities"})
print(cmd({"execute": "screendump", "arguments": {"filename": out}}))
time.sleep(1)
print(cmd({"execute": "quit"}))
