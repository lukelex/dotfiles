"""Compare both monitor implementations on loopback only, in private namespaces."""
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile


def isolate(root):
  for ns in ('net', 'mnt'):
    key = 'PARENT_NET_NS' if ns=='net' else 'PARENT_MOUNT_NS'
    if os.readlink('/proc/self/ns/'+ns) == os.environ[key]:
      raise RuntimeError('Private network and mount namespaces required')
  subprocess.run(['ip','link','set','lo','up'],check=True)
  for addr in ['1.1.1.1','8.8.8.8']:
    subprocess.run(['ip','addr','add',addr+'/32','dev','lo'],check=True)
  for name,text in [('hosts','127.0.0.1 localhost example.com\n'),('nsswitch.conf','hosts: files\n')]:
    (root/name).write_text(text)
    subprocess.run(['mount','--bind',root/name,'/etc/'+name],check=True)
  for name in ('journalctl','nmcli'):
    (root/name).symlink_to('/usr/bin/true')
  return dict(HOME=str(root),PATH=str(root)+':/usr/bin:/bin')


if __name__ == '__main__':
  with tempfile.TemporaryDirectory() as tmp:
    root = Path(tmp)
    env = isolate(root)
    states = []
    for name,cmd in [('python',[sys.executable,'../../network-monitor/monitor.py']),('rust',[sys.argv[1]])]:
      path=root/name
      target='https://localhost:1/'
      run=subprocess.run([*cmd,'--once','--state-dir',path,'--https-target',target],env=env,
        timeout=12,check=True,capture_output=True)
      log=path/'monitor.jsonl'
      assert log.stat().st_mode & 0o077 == 0
      records=[json.loads(line) for line in log.read_text().splitlines()]
      assert [r['kind'] for r in records]==['sample','transition','target_sample','target_transition','snapshot']
      sample,transition,targets,change,snapshot=records
      states.append(transition['after'])
      assert sample['interface']=='lo' and sample['gateway'] is None
      assert sample['route']['ok'] and json.loads(sample['route']['output'])[0]['dev']=='lo'
      assert transition['before'] is None and change['after']=={target:False}
      assert 'http=000' in targets['probes'][target]['output']
      assert set(snapshot['diagnostics'])=={'addresses','routes','neighbours','networkmanager','kernel','dns_config','device','link'}
      assert len(run.stdout.splitlines())==2
    assert states[0]==states[1], states
    assert all(states[0][k] for k in ['internet_cloudflare','internet_google','dns']), states
    assert not states[0]['gateway'] and not states[0]['https']
