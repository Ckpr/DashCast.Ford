#!/usr/bin/env python3
"""校验可选 CI 版本参数，并同步主应用、扩展和生成项目。"""
import argparse
import os
import pathlib
import plistlib
import re
import subprocess
import sys

root = pathlib.Path(__file__).resolve().parents[1]
parser = argparse.ArgumentParser()
parser.add_argument('--validate-only', action='store_true')
args = parser.parse_args()
version = os.environ.get('REQUESTED_VERSION', '').strip()
number = os.environ.get('REQUESTED_BUILD_NUMBER', '').strip()
if version and not re.fullmatch(r'(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)', version):
    raise SystemExit('version 必须是 1.0.0 形式的三段数字。')
if number and not re.fullmatch(r'[1-9]\d{0,8}', number):
    raise SystemExit('build_number 必须是最多九位的正整数。')
app_path = root / 'App/Info.plist'
widget_path = root / 'Activity/Info.plist'
app = plistlib.loads(app_path.read_bytes())
widget = plistlib.loads(widget_path.read_bytes())
selected_version = version or app['CFBundleShortVersionString']
selected_number = number or app['CFBundleVersion']
if not version and widget['CFBundleShortVersionString'] != selected_version:
    raise SystemExit('主应用与扩展的源码版本不一致。')
print(f'DashCast.Haojue version={selected_version} build={selected_number}')
if args.validate_only:
    raise SystemExit(0)
if version:
    app['CFBundleShortVersionString'] = version
    widget['CFBundleShortVersionString'] = version
if number:
    app['CFBundleVersion'] = number
if version or number:
    app_path.write_bytes(plistlib.dumps(app, sort_keys=False))
    widget_path.write_bytes(plistlib.dumps(widget, sort_keys=False))
subprocess.run([sys.executable, str(root / 'Tools/generate_project.py')], check=True)
