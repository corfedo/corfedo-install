#!/usr/bin/env python3
"""Checks that every CORFEDO_ key of every platform process is under a configuration section that the platform declares
(describe-configuration) for the process's serving profile or operator command. The processes are the platform services of
bundle/compose.yaml, with the keys of every env file a service may select, or, with --manifest, the containers of a
rendered chart that are named platform, every container and init container of its setup Job, the Job with the label
corfedo.ai/job=setup, each of which runs the operator command its arguments give, and the container named toolbox, in
which any operator command runs (PyYAML reads the manifest; - is standard input). The engine containers of the chart's search and indexer pods are not platform processes: their CORFEDO_
variables are the engine's, which the platform does not describe, and are not checked. The description comes from the
image or, with --description, from a file that describe-configuration wrote.

Usage: scripts/check-configuration.py [PLATFORM_IMAGE] [--description FILE] [--manifest FILE]
"""
import argparse
import json
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
COMPOSE = ROOT / 'bundle/compose.yaml'


def key_of(variable, prefix):
    """The configuration key of an environment variable: CORFEDO_A__B__C is A:B:C."""
    return variable.removeprefix(prefix).replace('__', ':')


def under(key, section):
    key, section = key.casefold(), section.casefold()
    return key == section or key.startswith(section + ':')


def nearest(key, sections):
    """The declared section that shares the most leading segments with the key, or none when no first segment matches."""
    def shared(section):
        count = 0
        for a, b in zip(key.casefold().split(':'), section.casefold().split(':')):
            if a != b: break
            count += 1
        return count
    best = max(sections, key=shared, default=None)
    return best if best is not None and shared(best) else 'none'


def declared_sections(description, process, command):
    """serve --profile NAME reads its profile's sections and an operator command the sections listed for it; platform-setup
    and the chart's toolbox, which have no command of their own, run any operator command."""
    if command[:2] == ['serve', '--profile'] and len(command) == 3:
        profile = command[2]
        sections = [entry['section'] for entry in description['sections'] if profile in entry['profiles']]
        if not sections: sys.exit(f'{process}: the platform image declares no profile {profile}.')
        return f'profile {profile}', sections
    if not command:
        return 'the operator commands', [entry['section'] for entry in description['commands']]
    sections = [entry['section'] for entry in description['commands']
                if any(command[:len(name.split())] == name.split() for name in entry['commands'])]
    if not sections: sys.exit(f'{process}: the platform image declares no command {" ".join(command)}.')
    return f'command {" ".join(command)}', sections


def describe(image):
    described = subprocess.run(['docker', 'run', '--rm', image, 'describe-configuration', '--output', '/dev/stdout'],
                               capture_output=True, text=True)
    if described.returncode:
        sys.stderr.write(described.stderr)
        sys.exit(f'describe-configuration failed in {image}.')
    return json.loads(described.stdout)


def env_file_variables(path):
    """The variable names of a service env_file whose path may hold ${...}: those of every bundle file the path matches, which
    is one file per choice (identity/${CORFEDO_IDENTITY_PROVIDER}.env is identity/bundled.env and identity/own.env)."""
    pattern = re.sub(r'\$\{[^}]*\}', '*', path)
    files = sorted(Path(pattern).parent.glob(Path(pattern).name))
    if not files: sys.exit(f'No bundle file matches the env_file {path}.')
    return [line.split('=', 1)[0].strip() for file in files for line in file.read_text().splitlines()
            if line.strip() and not line.lstrip().startswith('#')]


def compose_processes():
    """The platform services of the bundle as (name, command, variable names), with the variables of their env files."""
    # Only the keys matter, so the file is read without interpolation and needs no installation values; Compose then
    # leaves env_file paths unresolved and unread.
    resolved = json.loads(subprocess.check_output(
        ['docker', 'compose', '-f', str(COMPOSE), '--profile', '*', 'config', '--no-interpolate', '--format', 'json'], text=True))
    return [(name, service.get('command') or [],
             list(service.get('environment') or {}) + [variable for entry in service.get('env_file') or []
                                                         for variable in env_file_variables(entry['path'])])
            for name, service in resolved['services'].items() if 'CORFEDO_PLATFORM_IMAGE' in service.get('image', '')]


def manifest_processes(path):
    """The platform containers of the manifest's pod templates as (Kind/name[ container], arguments, variable names): the ones
    named platform, in the setup Job every container and init container, whose arguments are its operator command, and the
    one named toolbox, which has no command."""
    import yaml
    with (sys.stdin if path == '-' else open(path)) as file: documents = [document for document in yaml.safe_load_all(file) if document]
    processes = []
    for document in documents:
        setup = document.get('kind') == 'Job' and (document['metadata'].get('labels') or {}).get('corfedo.ai/job') == 'setup'
        pod = ((document.get('spec') or {}).get('template') or {}).get('spec') or {}
        for container in (pod.get('initContainers') or []) + (pod.get('containers') or []):
            name, arguments = container.get('name'), container.get('args') or []
            process = f"{document['kind']}/{document['metadata']['name']}"
            if setup:
                process = f'{process} {name}'
                if not arguments: sys.exit(f'{process} has no command.')
            elif name == 'toolbox': arguments = []
            elif name != 'platform': continue
            processes.append((process, arguments, [variable['name'] for variable in container.get('env') or []]))
    return processes


def main():
    parser = argparse.ArgumentParser(usage=__doc__.strip().splitlines()[-1].removeprefix('Usage: '))
    parser.add_argument('image', nargs='?')
    parser.add_argument('--description')
    parser.add_argument('--manifest')
    arguments = parser.parse_args()
    if (arguments.image is None) == (arguments.description is None): parser.error('Give the platform image or --description FILE.')
    if arguments.description:
        with open(arguments.description) as file: description = json.load(file)
    else: description = describe(arguments.image)
    declared_by = arguments.description or arguments.image
    source = arguments.manifest or 'bundle/compose.yaml'
    processes = manifest_processes(arguments.manifest) if arguments.manifest else compose_processes()
    if not processes: sys.exit(f'{source} has no platform process.')
    prefix = description['environmentPrefix']
    offenders, checked = [], 0
    for name, command, variables in sorted(processes):
        label, sections = declared_sections(description, name, command)
        for variable in sorted(variables):
            if not variable.startswith(prefix): continue
            checked += 1
            key = key_of(variable, prefix)
            if not any(under(key, section) for section in sections):
                offenders.append(f'{name}: {variable} is not under a section declared for {label}; nearest: {nearest(key, sections)}')
    for line in offenders: print(line, file=sys.stderr)
    if offenders: sys.exit(f'{len(offenders)} {prefix} keys in {source} are not declared by {declared_by}.')
    print(f'{checked} {prefix} keys of {len(processes)} platform processes in {source} are declared by {declared_by}.')


if __name__ == '__main__':
    main()
