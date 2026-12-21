"""Display transactions with private command shims. Never use a real compositor."""
import argparse
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import time

from benchmark import compare, RUST
from hypr_socket import compositor
from service_benchmark import SETTINGS, batch
from services import executable


def exercise(root, session, args):
  config=root/'dotfiles/linux/config'
  hooks=config/'autorandr'
  hooks.mkdir(parents=True)
  executable(hooks/'block','exit 0')
  executable(hooks/'postswitch','echo "$DOTFILES_MONITOR_SWITCH $DOTFILES_MONITOR_DISPLAY_COUNT" >> "$HOME/postswitch"')
  store=root/'profiles.json'
  store.write_text('{"version":1,"automatic":true,"profiles":[]}')
  env=dict(PATH=f'{root}:/usr/bin:/bin',HOME=str(root),XDG_CONFIG_HOME=str(root/'.config'),XDG_RUNTIME_DIR=str(root),
           DOTFILES_MONITOR_PROFILES=str(store),XDG_SESSION_TYPE=session,HYPRLAND_INSTANCE_SIGNATURE='fixture')
  cmd=[args.binary,'monitors']
  # Python resolves hooks relative to __file__; keep both implementations
  # on the fixture hooks, including after a mid-trial backend change.
  reference=config/'system-settings/monitors.py'
  reference.parent.mkdir()
  reference.write_bytes((SETTINGS/'monitors.py').read_bytes())
  env['PYTHONPATH']=str(SETTINGS)
  env['PYTHONDONTWRITEBYTECODE']='1'
  legacy=[sys.executable,'-B',reference]
  def run(*argv, fail=False, helper=cmd):
    out=subprocess.run([*helper,*argv],capture_output=True,timeout=8,text=True,env=env)
    assert (out.returncode!=0)==fail,(argv,out.stderr)
    if out.stdout and not fail:
      return json.loads(out.stdout)
  def same(*argv):
    value=run(*argv)
    reference=run(*argv,helper=legacy)
    assert value==reference,(argv,value,reference)
    return value
  # Each apply must see the ready token, even when it will fail.
  executable(root/'guard-check', '''set -eu
    cd "$HOME"/dotfiles-monitors-*
    grep -F "$(cat guard-ready)" pending >/dev/null
    if [ -f "$HOME/reject" ]; then rm "$HOME/reject"; exit 1; fi''')
  executable(root/'autorandr','''case "$1" in
    --config) cat "$HOME/layout";;
    --fingerprint) cat "$HOME/fingerprint";;
    --load) cat "$XDG_CONFIG_HOME/autorandr/trial/config" >> "$HOME/applied"; guard-check;;
    *) exit 1;;
  esac''')
  executable(root/'xrandr','''if [ "$1" = --verbose ]; then
    printf 'DP-99 connected\\n  max bpc: 12\\n  subconnector: HDMI\\n  1920x1080 (0x1) 529.200MHz *current\\n'
  else printf 'DP-99 connected\\n  1920x1080 60*+ 60\\n  2560x1440 60\\n'; fi''')
  executable(root/'hyprctl','''case "$1" in
    -j) cat "$HOME/layout";;
    eval) echo "$2" >> "$HOME/applied"; guard-check && echo ok || echo "Lua error";;
    *) exit 1;;
  esac''')
  layout=root/'layout'
  applied=root/'applied'
  monitor=dict(name='DP-99',description='Example panel',x=-100,y=-12,width=1920,height=1080,
               currentFormat='XRGB2101010',availableModes=['1920x1080@60Hz','2560x1440@60.00Hz'])
  if session=='x11':
    layout.write_text('output DP-99\nmode 1920x1080\nrate 60\npos 0x0\nprimary\ntransform 0.8,0,0,0,0.8,0,0,0,1\n')
    fingerprint=root/'fingerprint'
    fingerprint.write_text('DP-99 --CONNECTED-BUT-EDID-UNAVAILABLE--DP-99\n')
    missing=same('snapshot')['outputs'][0]
    assert missing['identity']=='edid:--CONNECTED-BUT-EDID-UNAVAILABLE--DP-99'
    assert missing['description']=='DP-99' and missing['modes']
    for helper in (cmd,legacy):
      run('apply',json.dumps([missing]),helper=helper,fail=True)
    assert not applied.exists() and not list(root.glob('dotfiles-monitors-*/pending'))
    fingerprint.write_text('DP-99 --CONNECTED-BUT-EDID-UNAVAILABLE--DP-98\n')
    for helper in (cmd,legacy):
      run('snapshot',helper=helper,fail=True)
    fingerprint.write_text('DP-99 aabb\n')
    original=root/'.config/autorandr/Desk'
    original.mkdir(parents=True)
    (original/'config').write_bytes(layout.read_bytes())
    (original/'setup').write_text('DP-99 aabb\n')
    same('import-autorandr',original.parent)
    run('import')
    (original/'config').write_text('output DP-99\nmode 1920x1080\ntransform 1,0.2,0,0,1,0,0,0,1\n')
    run('import',fail=True)
    assert same('details','DP-99')['activeBpc'] is None
  else:
    layout.write_text(json.dumps([monitor]))
  current=same('snapshot')['outputs'][0]
  output={k:v for k,v in current.items() if k not in ('description','modes','tenBitAvailable','colorDepthReason')}
  profile=dict(name='Portable',session=session,outputs=[dict(output,connector='DP-11')],preferred=True)
  run('save',json.dumps(profile))
  snapshot=same('snapshot')
  assert snapshot['profiles'][-1]['current']
  if session=='x11':
    assert not snapshot['profiles'][0]['preferred']
  before=store.read_bytes()
  channel=dict(module='monitor-snapshot',generation=1)
  def frame(op,**data):
    return json.dumps(dict(channel,op=op,data=data))+'\n'
  commands=frame('start')+frame('request')+frame('request',action='apply')+frame('request')+frame('stop')
  out=subprocess.run([args.binary,'serve'],input=commands,env=env,text=True,capture_output=True,check=True,timeout=10)
  ready,first,rejected,second,stopped=map(json.loads,out.stdout.splitlines())
  assert ready['event']=='ready' and stopped['event']=='stopped'
  assert rejected['data']['error']
  for reply in (first,second):
    assert reply['event']=='data' and json.loads(reply['data']['text'])==snapshot
  assert store.read_bytes()==before and not applied.exists()
  for patch in [dict(rate=0),dict(x=-1),dict(y=1.2),dict(enabled=False),dict(connector='evil;'),dict(identity='bad\nvalue'),
                dict(mode='1x1'),dict(scale=5),dict(bitDepth=None),dict(bitDepth=True),dict(rotation='flip')]:
    run('save',json.dumps(dict(profile,name='Bad',outputs=[dict(output,**patch)])),fail=True)
  run('save',json.dumps(profile),fail=True)
  assert store.read_bytes()==before
  run('rename','Portable','Office')
  run('automatic','false')
  assert not same('snapshot')['automatic']
  run('delete','Office')
  run('apply',json.dumps([dict(output,rate=120)]),fail=True)
  run('apply',json.dumps([output,output]),fail=True)
  run('apply',json.dumps([dict(output,identity='other')]),fail=True)
  assert not applied.exists()
  trial=lambda **change:run('apply',json.dumps([dict(output,**change)]))['token']
  runtime=next(root.glob('dotfiles-monitors-*'))
  pending=runtime/'pending'
  token=trial(rate=59.94)
  run('keep','stale',fail=True)
  assert same('snapshot')['pending']['token']==token
  run('keep',token)
  assert not pending.exists()
  if session=='x11':
    assert (root/'postswitch').read_text()=='keep 1\n'
    assert 'transform 0.800000' in applied.read_text()
  else:
    assert 'bitdepth = 10' in applied.read_text()
    token=trial()
    layout.write_text(json.dumps([dict(monitor,currentFormat='XRGB8888')]))
    run('keep',token,fail=True)
    assert not pending.exists()
    layout.write_text(json.dumps([monitor]))
  (root/'reject').touch()
  run('apply',json.dumps([dict(output,mode='2560x1440')]),fail=True)
  assert not pending.exists() and applied.read_text().rfind('1920x1080')>applied.read_text().rfind('2560x1440')
  token=trial(mode='2560x1440')
  run('keep',token,fail=True)
  assert not pending.exists()
  token=trial()
  run('revert',token)
  assert not pending.exists()
  # A backend switch during a trial must preserve both the token and exact
  # numeric fields, even for decimals near a binary rounding boundary.
  state=run('apply',json.dumps([output]),helper=legacy)
  state['deadline']=1797731500.6581879
  temp=runtime/'replace'
  temp.write_text(json.dumps(state))
  temp.replace(pending)
  assert same('snapshot')['pending']==state
  run('revert',state['token'])
  run('revert',trial(),helper=legacy)
  assert not pending.exists()
  if session=='wayland':
    token=trial()
    layout.write_text(json.dumps([dict(monitor,name='eDP-1',description='Internal panel')]))
    applied.unlink()
    run('keep',token,fail=True)
    assert not pending.exists() and 'eDP-1' in applied.read_text()
    layout.write_text(json.dumps([monitor]))
  # No owner and no UI. Advance the saved deadline atomically and require
  # the independent guard to wake and recover, including fallback mode.
  trial(mode='2560x1440')
  data=json.loads(pending.read_text())
  data['monotonicDeadline']=time.monotonic()-1
  applied.unlink()
  (root/'reject').touch()
  temp=runtime/'replace'
  temp.write_text(json.dumps(data))
  temp.replace(pending)
  end=time.monotonic()+4
  while pending.exists():
    assert time.monotonic()<end,'rollback guard did not run'
    time.sleep(.02)
  assert applied.read_text().count('1920x1080')==2
  if args.runs:
    for operation in [['snapshot'],['details','DP-99'],['validate']]:
      compare(session+'-'+operation[0],dict(python=legacy+operation,rust=cmd+operation),args,lambda call:batch(call,env,10))


if __name__=='__main__':
  parser=argparse.ArgumentParser()
  parser.add_argument('binary',nargs='?',default=RUST)
  parser.add_argument('--runs',type=int,default=0)
  args=parser.parse_args()
  for session in ['x11','wayland']:
    with tempfile.TemporaryDirectory() as tmp:
      root = Path(tmp)
      def respond(request):
        if request == 'j/monitors all':
          return (root/'layout').read_text()
        assert request.startswith('/eval hl.monitor('), request
        with (root/'applied').open('a') as log:
          print(request.removeprefix('/eval '), file=log)
        checked = subprocess.run([root/'guard-check'],env=dict(HOME=tmp,PATH='/usr/bin:/bin'),timeout=2)
        return 'ok' if not checked.returncode else 'Lua error'
      with compositor(root,respond):
        exercise(root,session,args)
