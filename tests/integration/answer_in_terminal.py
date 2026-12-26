"""Runs a shell command in a terminal of its own, answers its "[Y/n]" question and prints what it showed.

usage: answer_in_terminal.py <answer> <command>
"""
import os
import pty
import sys

answer, command = sys.argv[1:]
pid, fd = pty.fork()
if pid == 0:
    os.execvp("sh", ["sh", "-c", command])
shown, answered = b"", False
while True:
    try:
        part = os.read(fd, 65536)
    except OSError:  # Linux reports the end this way
        break
    if not part:
        break
    shown += part
    if not answered and b"[Y/n] " in shown:
        os.write(fd, answer.encode() + b"\n")
        answered = True
sys.stdout.buffer.write(shown.replace(b"\r\n", b"\n"))
code = os.waitstatus_to_exitcode(os.waitpid(pid, 0)[1])
sys.exit(code if answered else code or 2)
