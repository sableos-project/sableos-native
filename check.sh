#!/bin/sh
# Restarts the Q25's magnetometer and prints what it reads for 20 seconds.
# The program is check.c, built for arm64.
set -e
f=$(mktemp)
base64 -d <<'B' | gzip -dc >"$f"
H4sICD6WLGsCA20ArVZvTFtVFD+vj761K3OQYfwzGAViLIV1/JO9qrg62BJYTeUNg8YYKKW6FijS
MgZBw5ssCwzNeBvOED8A8YO9wL65LI0mVokfnB8Movi1YEwgRM1Gh5BQnueW97Bt0E+7yevtvfec
3/md3zl9twNn7Gc1DAPq0MBdoKtZJi++tin7rx/YM8E9HrT4yeEnh+u0BDsbGJPmJxVoddYpdozi
9+8wJs2ziv3sHjVm71ObdJ6XNL+qhaQ50Y9y3eZ2d7e5/KRZHbqUePW/d7dy8AjGt2uGxKU49z2T
tL5yLD6faHX3nPCUuY6XQklpWXnFc5UneauzxdXqfhvkOWY+1p9GmtPFGzGWkTYateRjgNHf2Nzp
qIMjY/j9Jj4BTbaUa2R/mYr9naE7IAqnQRQw2M+TO1wI2M3KIc1QSK+FzGGNLkR0ouDxmngnwBjd
r2VEwYj2S+yRaYqr0YJEz3Vo9wHaU5wJnIMG1S53ehkfakvPLlEcdlTQc+JPkztXQ7UQfhCcO9Yb
PA/zpOAUIdUwb0K/1c8YsuwCKcgiRkQUVH/YHlh4SeEyLMujr1E+b4WrVE6Uz0XkQ+0pH8prj1O6
KEyyEy9OYoxUXvUUE/FuoR7wRrgqwopVgNiDuA8aUbisxEzN/eJ+uWOcCBuuSo1DY1ObRQ668mJy
QwViRnCfapXKJ+o4SzYaz5BYfw3BukphtmlxCGt3DZ86JlsyMEOh9DSsDXKwe4r4MGxWtukhc1Yr
CnZPIR9h4dwqazDLyGFmfFz4A3HtmM/IeMj/5xGQMt6b+fQvFszyM9AFO66FjK/Sjx7msst+9Bzn
byOmTpYbZt+33az7pnBkDe3btDDf4WnnP9TC/ULsjVceB/4y2ugZXQhjxPnF+r8kWwbYegp5xViQ
Nps05NccUdhEzTYaWXIL9V30cVLUkUaibK5Z7UXao1MBkCJsljkfbe8GwIq5jgUDNitBzXPZCu/B
WM2C4ZDthkkP0g/eNr5dox8Jotb3vF5+RAvWawxYsUYNfVgP0yHIpGdjHGROaJi41rSf6zB/7z0T
T/CM1jEf86O1U+tJdf8az6KOGszDtrXRWE02m05jDb4L0vzkQfr7YklsDqQL2Je0h4PIdRq5x/sY
tR7BXIoR+yPM9WEBbEUdWjLpDFfF638JrM2xq6Fl1IsUnSK0rzsKRGGlnCG0z9dRE8qB9t7/9SqN
c/sF6KNYFIfiUSwVR7VTe5Bi7deHS+hH9Qb0KUa9RYCKAT904TuuAV+PWSvVNmsQSk4O9EBXC2ob
QD3XZPmJKcTEvjXno5538HsO+iL36S84kO48DdKQxmYdftDE6zqyz+tK9WbiDfC6zFozMKfrHbL8
CeJIYwdBGngM7k/tyA2Jfa3Hvo46aN9XE8OV68I5T2FvIfb1wwLbVrzXBnd/CzLLzOtQ/9V1kOow
BxPqH1kHK81v5XOG4JkwjJgmmPQvvwl9RtRqpQhCK/hOWS4ASW6CvqWjsBXXbQbiuqnvF8SOx7B7
fG1u//NGu73GWFZuKbXwAC+3v+vxuY2udqfvHWOP2x/wdPr2Di3+zlZntxMs3e7ebrC0BAJgcXV2
dLh9uApcCHT7u50t8EgGozxlyrqZMSrz7tqeYp+RstYn3HnJ92Tq/bg70lL8Dyt3NQup92XqPbm/
f5YSvyRlX/Uv2SffxDknIXbiKFb+hzz7H/7q+AfONMYx2AgAAA==
B
chmod +x "$f"
for r in /sys/class/regulator/*; do
	echo "$(cat "$r/name" "$r/microvolts" "$r/state" 2>/dev/null | tr '\n' ' '),"
done | tr '\n' ' '
echo
sudo "$f" || true
rm "$f"
