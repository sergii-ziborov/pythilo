"""The bundled pip, run in this interpreter against one project's packages."""

import csv
import importlib
import io
import json
import logging
import os
import re
import sys
import threading
import time
import warnings
from pathlib import Path
from tempfile import TemporaryDirectory

# runner captures this module before adding a project's import paths. Keep
# the matching pip entry point, even for older projects that installed a
# different version of pip into their site-packages.
try:
    import pip as _runtime_pip
except ModuleNotFoundError:
    _runtime_pip = None

# pip's temp directory registry, loggers and build tracker are process-wide.
_pip_lock = threading.Lock()


def _key(name):
    return re.sub(r"[-_.]+", "-", name).lower()


def _bundled_native_packages():
    """Packages available from the app and from installed runtime packs."""
    pinned = {}
    for root in sys.path:
        if not isinstance(root, str) or not root.endswith("/app_packages") or not os.path.isdir(root):
            continue
        for name in os.listdir(root):
            if not name.endswith(".dist-info"):
                continue
            distribution, _, version = name.removesuffix(".dist-info").rpartition("-")
            pinned[_key(distribution)] = version
    return pinned


HELP = """usage: pip <command> [options]
  install PACKAGE... | -r requirements.txt   install wheels into this project (-U, --pre, --no-deps, -i URL work)
  uninstall [-y] PACKAGE... | -r FILE         remove packages from this project
  list [-o | --outdated] [--format=json]     installed packages (project and bundled)
  freeze                                     project packages as requirements
  show [-f] PACKAGE...                       details, dependencies and files
  check                                      look for broken dependencies
  download PACKAGE [-d folder]               fetch wheels without installing
  index versions PACKAGE                     versions available on PyPI
  inspect | hash | config | cache | debug    as in pip
  lock | wheel                               lock requirements or collect wheels
  pip help COMMAND or pip COMMAND --help     all options of a command
Packages for this project live in {site}.
Pure-Python wheels install from PyPI. Compiled packages work only if Pythilo bundles them.
For NumPy, PyTorch and Pydantic, install their runtime packs in Downloads.
"""


def pip(args, site, *, local_package=None):
    if local_package is not None:
        if args[:1] != ["install"] or not isinstance(local_package, str) or not local_package:
            print("Select one package version to install in this project.", file=sys.stderr)
            return 2
        local_package = _key(local_package)
        if local_package == "pip":
            print("Pythilo includes its own pip. Update the app to update pip.", file=sys.stderr)
            return 2
    if not args or args[0] in ("-h", "--help") or args == ["help"]:
        print(HELP.format(site=site), end="")
        return 0
    if _runtime_pip is None:
        print("The embedded pip package is missing from this build.", file=sys.stderr)
        return 1
    if args[0] in ("-V", "--version") or args == ["-v"]:
        print(f"pip {_runtime_pip.__version__} (Python {sys.version.split()[0]}), installing into {site}")
        return 0
    if not _pip_lock.acquire(blocking=False):
        print("Another pip command is running. Wait for it to finish and try again.", file=sys.stderr)
        return 1
    previous_logger = logging.getLoggerClass()
    try:
        site = Path(site).absolute()
        if site.parent.is_symlink() or site.is_symlink():
            raise ValueError("the project's package directory cannot be a symbolic link")
        site.mkdir(parents=True, exist_ok=True)
        # On a project's first install the runner has not seen this folder.
        # Make it visible to the resolver and to later commands on this line.
        if str(site) not in sys.path:
            sys.path.insert(0, str(site))
        with warnings.catch_warnings():
            return _dispatch(args, site, local_package)
    except (ValueError, OSError) as error:
        print(f"pip: {error}", file=sys.stderr)
        return 1
    finally:
        logging.setLoggerClass(previous_logger)
        _pip_lock.release()


def _dispatch(args, site, local_package):
    if args in (["list"], ["freeze"]):
        for dist in sorted(_distributions(site), key=lambda d: _key(d.name)):
            if args[0] == "freeze":
                print(f"{dist.name}=={dist.version}")
            else:
                print(f"{dist.name:<30} {dist.version}  project")
        if args[0] == "list":
            for name, version in sorted(_bundled_native_packages().items()):
                print(f"{name:<30} {version}  bundled")
        return 0

    from pip._internal.utils._log import VerboseLogger
    logging.setLoggerClass(VerboseLogger)
    from pip._internal.cli.main_parser import create_main_parser
    from pip._internal.commands import commands_dict, create_command

    # Parse global options without pip's subprocess dispatch for --python.
    options, remaining = create_main_parser().parse_args(args)
    if options.python:
        print("pip uses the Python interpreter inside Pythilo.", file=sys.stderr)
        return 2
    if not remaining:
        print(HELP.format(site=site), end="")
        return 0
    name, *rest = remaining
    if name == "help" and rest:
        name, rest = rest[0], ["--help"]
    if name == "search":
        print("PyPI retired pip search. Use pip index versions <package> or search pypi.org.", file=sys.stderr)
        return 2
    if name not in commands_dict:
        print(f"pip {name} is not a pip command. pip help lists them.", file=sys.stderr)
        return 2
    arguments = ["--no-input", "--disable-pip-version-check", "--no-color", *args[:len(args) - len(remaining)]]
    if name == "install":
        command = _install_command(site, "--isolated" in args, local_package)
    else:
        command = create_command(name, isolated="--isolated" in args)
    if name in ("install", "download", "wheel", "lock"):
        arguments.extend(["--only-binary", ":all:", "--progress-bar", "off"])
        _wheels_only(command)
    custom_scope = any(arg in ("--path", "--user") or arg.startswith("--path=") for arg in rest)
    if name in ("freeze", "list") and not custom_scope:
        # The project's site-packages is this interpreter's local environment.
        rest = [arg for arg in rest if arg not in ("--local", "-l")]
        arguments.extend(["--path", str(site)])
    if name == "uninstall":
        command.run = lambda options, names: _uninstall(command, options, names, site)
    # platformdirs treats iOS like Unix and defaults to ~/.cache/pip. The
    # sandbox only allows writes in selected subdirectories of the app home.
    # Use the host's Library/Caches/python directory as the default, before
    # pip applies its config, environment and CLI overrides and checks access.
    from . import cache_root

    if cache_root:
        command.parser.set_defaults(cache_dir=os.path.join(cache_root, "pip"))
    command.parser.prog = f"pip {name}"
    return _run_pip(command, [*arguments, *rest])


def _run_pip(command, arguments):
    """Use pip 26's command lifecycle without closing other tabs' log files."""
    from pip._internal.cli import base_command
    from pip._internal.utils import logging as pip_log

    logger = logging.getLogger("pip")
    vendor = logging.getLogger("pip._vendor")
    saved = logger.handlers, logger.level, logger.propagate, vendor.level
    setup = base_command.setup_logging
    exception_hook = sys.excepthook
    environment = {key: os.environ.get(key) for key in ("PIP_NO_INPUT", "PIP_EXISTS_ACTION")}

    def setup_logging(verbosity, no_color, user_log_file):
        level = {1: 15, 0: logging.INFO, -1: logging.WARNING, -2: logging.ERROR}.get(
            verbosity, logging.DEBUG if verbosity > 1 else logging.CRITICAL
        )
        # Only pip's own loggers may be redirected. Its default dictConfig
        # closes every registered handler, including running web servers'.
        pip_log._stdout_console = pip_log.PipConsole(file=sys.stdout, no_color=True, soft_wrap=True)
        pip_log._stderr_console = pip_log.PipConsole(file=sys.stderr, no_color=True, soft_wrap=True)
        out = pip_log.RichPipStreamHandler(pip_log._stdout_console)
        out.addFilter(pip_log.MaxLevelFilter(logging.WARNING))
        out.setLevel(level)
        err = pip_log.RichPipStreamHandler(pip_log._stderr_console)
        err.setLevel(max(level, logging.WARNING))
        logger.handlers = [out, err]
        logger.propagate = False
        if user_log_file:
            logger.handlers.append(pip_log.BetterRotatingFileHandler(user_log_file, encoding="utf-8"))
        for handler in logger.handlers:
            handler.setFormatter(pip_log.IndentingFormatter("%(message)s"))
        logger.setLevel(logging.DEBUG if user_log_file else level)
        vendor.setLevel(logging.WARNING if verbosity < 2 else logging.DEBUG)
        return level

    try:
        base_command.setup_logging = setup_logging
        with command.main_context():
            return command._main(arguments)
    finally:
        base_command.setup_logging = setup
        sys.excepthook = exception_hook
        if logger.handlers is not saved[0]:
            for handler in logger.handlers:
                handler.close()
        logger.handlers = saved[0]
        logger.setLevel(saved[1])
        logger.propagate = saved[2]
        vendor.setLevel(saved[3])
        for key, value in environment.items():
            if value is None:
                os.environ.pop(key, None)
            else:
                os.environ[key] = value


def _wheels_only(command):
    # --only-binary filters index candidates. It doesn't cover direct URLs,
    # local source trees or editable requirements nested in requirements files.
    from pip._internal.exceptions import InstallationError
    from pip._internal.models.wheel import Wheel

    make_preparer = command.make_requirement_preparer

    def prepare(**kwargs):
        preparer = make_preparer(**kwargs)
        linked = preparer.prepare_linked_requirement

        def prepare_wheel(req, *args, **kwargs):
            if req.editable or not req.is_wheel:
                raise InstallationError("iOS requires a wheel. Source builds and editable installs are unavailable.")
            if command.name == "install":
                tags = Wheel(req.link.filename).file_tags
                if not any(tag.platform == "any" and tag.abi == "none" for tag in tags):
                    raise InstallationError("Native wheels cannot be installed on iOS. Check Downloads for a signed runtime.")
            return linked(req, *args, **kwargs)

        preparer.prepare_linked_requirement = prepare_wheel
        preparer.prepare_editable_requirement = prepare_wheel
        return preparer

    command.make_requirement_preparer = prepare


def _install_command(site, isolated, local_package):
    from pip._internal.commands import install
    from pip._internal.exceptions import CommandError

    # pip's process-lifetime import audit hook would reject later user imports.
    # No new distribution becomes importable until after pip has staged it.
    install._IMPORT_AUDIT_HOOK_INSTALLED = True

    class ProjectInstall(install.InstallCommand):
        def get_requirements(self, *args, **kwargs):
            requirements = super().get_requirements(*args, **kwargs)
            if local_package is not None:
                # Only the version picker requests a project-local copy. Check
                # pip's parsed input before changing any resolver candidates.
                roots = [req for req in requirements if not req.constraint]
                selected = roots[0] if len(roots) == 1 else None
                specs = list(selected.req.specifier) if selected and selected.req else []
                if (len(specs) != 1 or specs[0].operator != "==" or "*" in specs[0].version
                        or _key(selected.name) != local_package or selected.extras or selected.markers):
                    raise CommandError("Select one exact version of the named package, such as Django==6.0.0.")
            return requirements

        def run(self, options, args):
            # Validate parsed options, including --target=..., -tDIR, config
            # values and unambiguous optparse abbreviations.
            destinations = (options.target_dir, options.prefix_path, options.root_path)
            if any(path is not None for path in destinations) or options.use_user_site:
                raise CommandError(f"Packages always install into {site}. Omit --target, --prefix, --root and --user.")
            if options.editables or options.format_control.no_binary:
                raise CommandError("iOS requires prebuilt wheels. Omit --editable and --no-binary.")
            if options.platforms and options.platforms != ["any"]:
                raise CommandError("Project installations are limited to pure-Python wheels on iOS.")
            if options.abis or options.implementation or options.python_version:
                raise CommandError("Use pip download to select a different Python version or ABI.")
            if local_package and (options.ignore_installed or options.force_reinstall or options.only_dependencies):
                raise CommandError("A project-local selection cannot override installation of all dependencies.")
            options.platforms = ["any"]
            self.ignore_installed = options.ignore_installed
            with TemporaryDirectory(dir=site.parent, prefix="pip-") as work:
                staged = Path(work) / "install"
                options.target_dir = str(staged)
                # pip reports success as soon as it has populated its own
                # temporary directory. Publish that line only after commit.
                output = logging.getLogger("pip._internal.utils.misc")
                summary = []

                def defer_summary(record):
                    if record.getMessage().startswith("Successfully installed "):
                        summary.append(record)
                        return False
                    return True

                output.addFilter(defer_summary)
                try:
                    status = super().run(options, args)
                finally:
                    output.removeFilter(defer_summary)
                if status:
                    print("If a package needs native code, check its availability in Downloads.", file=sys.stderr)
                elif not options.dry_run and staged.is_dir() and any(staged.iterdir()):
                    names = {_key(dist.name) for dist in _distributions(staged)}
                    _commit(site, names, staged)
                    for record in summary:
                        output.handle(record)
                return status

        def make_resolver(self, **kwargs):
            # pip normally forces --ignore-installed for --target. Resolve
            # against this project's imports (including signed native APIs),
            # but never let pip uninstall anything from that environment.
            kwargs["ignore_installed"] = self.ignore_installed
            resolver = super().make_resolver(**kwargs)
            if local_package:
                # pip 26 snapshots installed distributions per resolver. Hide
                # only the selected bundled copy in this snapshot. Dependencies
                # and an existing copy in this project remain eligible as usual.
                installed = getattr(getattr(resolver, "factory", None), "_installed_dists", None)
                if not isinstance(installed, dict):
                    raise CommandError("This resolver does not support selecting a project-local package.")
                candidate = installed.get(local_package)
                if candidate and (not candidate.location or Path(candidate.location).resolve() != site.resolve()):
                    del installed[local_package]
            order = resolver.get_installation_order

            def stage_only(requirements):
                pending = order(requirements)
                for req in pending:
                    if _key(req.name) == "pip":
                        raise CommandError("Pythilo includes its own pip. Update the app to update pip.")
                    req.should_reinstall = False
                return pending

            resolver.get_installation_order = stage_only
            return resolver

    return ProjectInstall("install", "Install packages.", isolated=isolated)


def _uninstall(command, options, args, site):
    from pip._internal.exceptions import CommandError
    from pip._internal.req import parse_requirements
    from pip._vendor.packaging.requirements import Requirement

    for filename in options.requirements:
        for parsed in parse_requirements(filename, session=command.get_default_session(options), options=options):
            args.append(parsed.requirement)
    if not args:
        raise CommandError("pip uninstall needs a package.")
    try:
        requested = {_key(Requirement(arg).name) for arg in args}
    except ValueError as error:
        raise CommandError(str(error)) from error
    available = {_key(dist.name) for dist in _distributions(site)}
    missing = requested - available
    for name in sorted(missing):
        print(f"{name} is not installed in this project.", file=sys.stderr)
    removing = requested & available
    if removing:
        _commit(site, removing)
        for name in sorted(removing):
            print(f"Removed {name}")
    return int(bool(missing))


def _distributions(site):
    from importlib import metadata

    return [dist for dist in metadata.distributions(path=[str(site)]) if dist.name]


def _owned_files(site, names):
    """Keep files shared with another distribution, even in a namespace package."""
    from pip._internal.exceptions import CommandError

    resolved = site.resolve()
    remove, keep = set(), set()
    for dist in _distributions(site):
        paths = remove if _key(dist.name) in names else keep
        record = dist.read_text("RECORD")
        if not record:
            if paths is remove:
                raise CommandError(f"Cannot safely remove {dist.name}. Its installation RECORD is missing.")
            continue
        for row in csv.reader(io.StringIO(record)):
            if not row:
                continue
            relative = Path(row[0])
            # pip installs scripts two levels above purelib, then moves the
            # bin folder into --target without rewriting those RECORD entries.
            if relative.parts[:3] == ("..", "..", "bin"):
                relative = Path(*relative.parts[2:])
            # A RECORD can include paths to scripts outside the library tree.
            # Never trust it to remove absolute paths or follow parent links.
            if relative.is_absolute() or ".." in relative.parts:
                continue
            path = site / relative
            if paths is keep or (path.is_file() and path.resolve() == resolved / relative):
                paths.add(relative)
    return remove - keep, keep


def _commit(site, names, staged=None):
    """Merge by file, so a wheel can't replace another package's whole folder.

    Move replaced files aside until the manifest is published. The backup is
    on the same volume and can be restored after an I/O failure or Stop.
    """
    from pip._internal.exceptions import CommandError

    removing, kept = _owned_files(site, names)
    incoming = set()
    resolved = site.resolve()
    if staged:
        for path in staged.rglob("*"):
            if path.is_symlink() or path.suffix.lower() in (".so", ".dylib", ".fwork", ".pyd"):
                raise CommandError("A project wheel may contain only pure Python and data files.")
            if not path.is_file():
                continue
            relative = path.relative_to(staged)
            target = site / relative
            if target.resolve() != resolved / relative:
                raise CommandError(f"Unsafe package path: {relative}")
            if target.exists() and not target.is_file():
                raise CommandError(f"Cannot replace an existing directory with a package file: {relative}")
            if relative in kept and target.is_file():
                if target.read_bytes() == path.read_bytes():
                    continue
                raise CommandError(f"Another distribution already owns {relative}.")
            incoming.add(relative)
    with TemporaryDirectory(dir=site.parent, prefix="rollback-") as work:
        backup = Path(work) / "files"
        replaced, added = [], []
        try:
            for relative in removing | incoming:
                target = site / relative
                if target.is_file():
                    saved = backup / relative
                    saved.parent.mkdir(parents=True, exist_ok=True)
                    replaced.append(relative)
                    target.replace(saved)
            for relative in incoming:
                target = site / relative
                target.parent.mkdir(parents=True, exist_ok=True)
                added.append(target)
                (staged / relative).replace(target)
            importlib.invalidate_caches()
            _write_manifest(site, Path(work) / "manifest.json")
        except BaseException as error:
            for path in added:
                path.unlink(missing_ok=True)
            for relative in replaced:
                if (backup / relative).is_file():
                    (backup / relative).replace(site / relative)
            _prune_empty_parents(site, incoming)
            importlib.invalidate_caches()
            if isinstance(error, OSError):
                raise CommandError(f"Package changes rolled back. {error}") from error
            raise
    _prune_empty_parents(site, removing)


def _prune_empty_parents(site, files):
    for parent in sorted({(site / relative).parent for relative in files}, reverse=True):
        while parent != site:
            try:
                parent.rmdir()
            except OSError:
                break
            parent = parent.parent


def _write_manifest(site, temporary):
    manifest = {
        "python": sys.version.split()[0],
        "platform": sys.platform,
        "written": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()),
        "packages": {dist.name: dist.version for dist in _distributions(site)},
        "bundled": _bundled_native_packages(),
    }
    temporary.write_text(json.dumps(manifest, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    temporary.replace(site.parent / "environment.json")
