"""Build the SMB Manager and SMB Manager Server jars for ZombieBuddy (official patch system only).

Each jar is compiled twice from this tree and must come out byte for byte the same. Neither jar may reference the
SMB Runtime, the Java instrumentation API, a class file transformer, the class file API or the ZombieBuddy loader
internals. At the end both jars are compared with the ones in Contents/mods/<mod>/42/media/java/<mod>.jar.

Usage (from anywhere):
  python -I source/Tools/build_manager.py --game-jar <42.22.2 projectzomboid.jar> --zb-jar <ZombieBuddy.jar 2.3.4>
      --jdk <jdk-25.0.4 folder> [--out <new folder>]
"""
import argparse
import hashlib
import json
import subprocess
import sys
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SOURCE = ROOT / 'source' / 'Development'
CONTENTS = ROOT / 'Contents' / 'mods'
PINNED = {
    'javac.exe': '1AB76798CDA580B3DD0CD07102992083ED153BBC5CBB6E6CF04E461DF1802D28',
    'jar.exe': 'AFD9EA7B59C398ECB30F387D00ACC2260FC3A971E7C3A3A1AFC259EB01ABDA09',
    'ZombieBuddy.jar': 'EB79B9876332010733A8E0D7CE4FE0377846059A9E28859029E2A0FB449F6CF2',
    'projectzomboid.jar': '3C4A7C5F149D784758C6FB5F8FA85F3A21D572E38BC081400E89035F8120D287',
}
DATE = '--date=2026-12-08T00:00:00Z'
RUNTIME_REFERENCE = b'com/simbaproduz/smbruntime'
FORBIDDEN = [b'java/lang/instrument', b'g_instrumentation', b'ClassFileTransformer', b'java/lang/classfile',
             b'objectweb/asm', b'retransformClasses', b'zombie_buddy/Loader']
JDK = None


def sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest().upper()


def run(label, cmd, log):
    result = subprocess.run([str(c) for c in cmd], capture_output=True, text=True, encoding='utf-8',
                            errors='replace')
    log.append({'step': label, 'exit': result.returncode, 'output': (result.stdout + result.stderr)[-3000:]})
    if result.returncode != 0:
        raise SystemExit(f'{label} failed:\n{result.stdout}\n{result.stderr}')


def manager_sources():
    return sorted((SOURCE / 'manager' / 'java').rglob('*.java'))


def server_sources():
    return sorted((SOURCE / 'manager-server' / 'java').rglob('*.java'))


def build(mod, sources, classpath, out, log, version, package):
    jars = []
    manifest = out / f'{mod}-MANIFEST.MF'
    manifest.write_bytes((f'Manifest-Version: 1.0\r\nImplementation-Title: {mod}\r\n'
                          f'Implementation-Version: {version}\r\nImplementation-Vendor-Id: com.simbaproduz\r\n'
                          '\r\n').encode('utf-8'))
    for label in ('a', 'b'):
        classes = out / f'{mod}-classes-{label}'
        classes.mkdir()
        run(f'{mod}-javac-{label}', [JDK / 'javac.exe', '-encoding', 'UTF-8', '--release', '25', '-Xlint:all',
                                     '-Werror', '-proc:none', '-cp', classpath, '-d', classes, *sources], log)
        jar = out / f'{mod}-{label}.jar'
        run(f'{mod}-jar-{label}', [JDK / 'jar.exe', '--create', '--file', jar, '--manifest', manifest, DATE,
                                   '-C', classes, '.'], log)
        jars.append(jar)
    if sha(jars[0]) != sha(jars[1]):
        raise SystemExit(f'Non-reproducible jar: {mod}')
    prefix = package.replace('.', '/') + '/'
    with zipfile.ZipFile(jars[0]) as archive:
        names = [n for n in archive.namelist() if n.endswith('.class')]
        foreign = [n for n in names if not n.startswith(prefix)]
        tests = [n for n in names if 'Proof' in n or n.endswith('Test.class')]
        runtime = [n for n in names if RUNTIME_REFERENCE in archive.read(n)]
        forbidden = [f'{n}:{item.decode()}' for n in names for item in FORBIDDEN if item in archive.read(n)]
        patches = [n for n in names if '/Patch' in n or '/Relogio' in n]
    if foreign or tests or runtime or forbidden:
        raise SystemExit(f'{mod}: foreign={foreign} tests={tests} runtime={runtime} forbidden={forbidden}')
    if prefix + 'Main.class' not in names:
        raise SystemExit(f'{mod}: Main is not in {package}')
    return jars[0], len(names), len(patches)


def main():
    global JDK
    parser = argparse.ArgumentParser()
    parser.add_argument('--out', default=str(ROOT / 'out'))
    parser.add_argument('--game-jar', required=True)
    parser.add_argument('--zb-jar', required=True)
    parser.add_argument('--jdk', required=True)
    parser.add_argument('--version-manager', default='0.2.0')
    parser.add_argument('--version-server', default='0.23.0')
    args = parser.parse_args()
    JDK = Path(args.jdk) / 'bin'
    out = Path(args.out)
    if out.exists() and any(out.iterdir()):
        raise SystemExit('Output folder must be new or empty')
    out.mkdir(parents=True, exist_ok=True)
    game, zb = Path(args.game_jar), Path(args.zb_jar)
    inputs = {'javac.exe': JDK / 'javac.exe', 'jar.exe': JDK / 'jar.exe', 'ZombieBuddy.jar': zb, 'projectzomboid.jar': game}
    for name, path in inputs.items():
        if sha(path) != PINNED[name]:
            raise SystemExit(f'Pinned input drift: {path} is not the {name} these jars were made with')
    log = []
    classpath = f'{game};{zb}'
    receipt = {'schema': 'smb-manager-zombiebuddy-natural-build-v1', 'gameJarSha256': sha(game),
               'zombieBuddySha256': sha(zb), 'jars': {}}
    plan = [('SMB_Manager', manager_sources(), args.version_manager, 'com.simbaproduz.manager.runtime'),
            ('SMB_ManagerServer', server_sources(), args.version_server, 'com.simbaproduz.managerserver.runtime')]
    same = True
    for mod, sources, version, package in plan:
        jar, count, patches = build(mod, sources, classpath, out, log, version, package)
        shipped = CONTENTS / mod / '42' / 'media' / 'java' / f'{mod}.jar'
        receipt['jars'][mod] = {'version': version, 'javaPkgName': package, 'sources': len(sources),
                                'classes': count, 'patchClasses': patches, 'sha256': sha(jar),
                                'contentsSha256': sha(shipped)}
        print(f'{mod} {version}: {count} classes ({patches} of patch), built {sha(jar)}, Contents {sha(shipped)}')
        same = same and sha(jar) == sha(shipped)
    receipt['log'] = log
    (out / 'receipt.json').write_text(json.dumps(receipt, indent=1), encoding='utf-8')
    print('SMB_MANAGER_ZOMBIEBUDDY_NATURAL_BUILD PASS', out / 'receipt.json')
    if not same:
        raise SystemExit('the built jars are NOT the same as the ones in Contents')
    print('SAME_AS_CONTENTS')


if __name__ == '__main__':
    sys.exit(main())
