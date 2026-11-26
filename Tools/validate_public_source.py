#!/usr/bin/env python3
"""检查公开仓库文件，保留许可证并拒绝本地认证材料。"""
import pathlib
import re
import subprocess

root = pathlib.Path(__file__).resolve().parents[1]
files = subprocess.check_output(['git', '-C', str(root), 'ls-files', '-z']).decode('utf-8').split('\0')
blocked = {'私有文件', 'AGENTS.md', '.local', 'offline-mfi', 'demo-server', 'appfile', 'Identity', 'xcuserdata', '__pycache__'}
extensions = {'.p12', '.p8', '.p7b', '.cer', '.pem', '.key', '.x963', '.mobileprovision',
              '.provisionprofile', '.ipa', '.apk', '.exe', '.log'}
secrets = re.compile(rb'-----BEGIN (?:[A-Z ]+ )?PRIVATE KEY-----|\bgh[pousr]_[A-Za-z0-9]{20,}|\bgithub_pat_[A-Za-z0-9_]{30,}')
for name in filter(None, files):
    path = pathlib.Path(name)
    if blocked.intersection(path.parts) or path.suffix.lower() in extensions:
        raise SystemExit(f'公开仓库不允许此文件：{name}')
    if secrets.search((root / path).read_bytes()):
        raise SystemExit(f'检测到疑似认证材料：{name}')
for required in ['LICENSE', 'NOTICE', 'THIRD_PARTY_NOTICES.txt', 'ThirdParty/BigInt-LICENSE.md']:
    if not (root / required).is_file():
        raise SystemExit(f'缺少许可证声明：{required}')
if 'GNU GENERAL PUBLIC LICENSE' not in (root / 'LICENSE').read_text(encoding='utf-8'):
    raise SystemExit('GPL 许可证正文缺失。')
print('PASS: public source exclusions, credential patterns and retained license notices')
