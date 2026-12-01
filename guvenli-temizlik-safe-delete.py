#!/usr/bin/env python3
import os
import stat
import sys


class SafetyError(Exception):
    pass


def open_home(home):
    home = os.path.abspath(home)
    flags = os.O_RDONLY | os.O_DIRECTORY | os.O_CLOEXEC
    return home, os.open(home, flags)


def open_parent_at_home(root_fd, home, path):
    target = os.path.abspath(path)
    if os.path.commonpath((home, target)) != home:
        raise SafetyError("yol HOME dizininin dışında")

    relative = os.path.relpath(target, home)
    parts = relative.split(os.sep)
    if relative == "." or any(part in ("", ".", "..") for part in parts):
        raise SafetyError("geçersiz HOME alt yolu")

    # Resolve each parent relative to pinned descriptors and refuse symlink components.
    current_fd = os.dup(root_fd)
    try:
        flags = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW | os.O_CLOEXEC
        for component in parts[:-1]:
            next_fd = os.open(component, flags, dir_fd=current_fd)
            os.close(current_fd)
            current_fd = next_fd
        return current_fd, parts[-1]
    except (OSError, ValueError, SafetyError):
        os.close(current_fd)
        raise


def open_regular_at_home(root_fd, home, path):
    parent_fd, name = open_parent_at_home(root_fd, home, path)
    try:
        flags = os.O_RDONLY | os.O_NOFOLLOW | os.O_CLOEXEC | os.O_NONBLOCK
        file_fd = os.open(name, flags, dir_fd=parent_fd)
        info = os.fstat(file_fd)
        if not stat.S_ISREG(info.st_mode):
            raise SafetyError("yol artık normal bir dosya değil")
        return parent_fd, name, file_fd, info
    except (OSError, ValueError, SafetyError):
        os.close(parent_fd)
        raise


def same_file_at_name(parent_fd, name, opened_info):
    current = os.stat(name, dir_fd=parent_fd, follow_symlinks=False)
    return (
        stat.S_ISREG(current.st_mode)
        and current.st_dev == opened_info.st_dev
        and current.st_ino == opened_info.st_ino
    )


def unchanged(opened_fd, original):
    current = os.fstat(opened_fd)
    return (
        stat.S_ISREG(current.st_mode)
        and current.st_dev == original.st_dev
        and current.st_ino == original.st_ino
        and current.st_size == original.st_size
        and current.st_mtime_ns == original.st_mtime_ns
        and current.st_ctime_ns == original.st_ctime_ns
        and current.st_nlink == original.st_nlink
    )


def equal_contents(left_fd, right_fd):
    while True:
        left = os.read(left_fd, 65536)
        right = os.read(right_fd, 65536)
        if left != right:
            return False
        if not left:
            return True


def snapshot(home, path):
    home, root_fd = open_home(home)
    parent_fd = file_fd = None
    try:
        parent_fd, name, file_fd, info = open_regular_at_home(root_fd, home, path)
        root_info = os.fstat(root_fd)
        print(
            "\t".join(
                str(value)
                for value in (
                    root_info.st_dev,
                    root_info.st_ino,
                    info.st_size,
                    info.st_dev,
                    info.st_ino,
                    info.st_mtime_ns,
                    info.st_ctime_ns,
                    info.st_nlink,
                )
            )
        )
        return 0
    finally:
        if file_fd is not None:
            os.close(file_fd)
        if parent_fd is not None:
            os.close(parent_fd)
        os.close(root_fd)


def remove(home, path, expected, keeper=None):
    (
        expected_root_dev,
        expected_root_ino,
        expected_size,
        expected_dev,
        expected_ino,
        expected_mtime,
        expected_ctime,
        expected_nlink,
    ) = expected
    home, root_fd = open_home(home)
    candidate_parent = candidate_fd = None
    keeper_parent = keeper_fd = None
    try:
        root_info = os.fstat(root_fd)
        if (root_info.st_dev, root_info.st_ino) != (expected_root_dev, expected_root_ino):
            raise SafetyError("HOME dizini seçildikten sonra değiştirilmiş")
        candidate_parent, candidate_name, candidate_fd, candidate = open_regular_at_home(
            root_fd, home, path
        )
        snapshot_values = (
            candidate.st_size,
            candidate.st_dev,
            candidate.st_ino,
            candidate.st_mtime_ns,
            candidate.st_ctime_ns,
            candidate.st_nlink,
        )
        if snapshot_values != (
            expected_size,
            expected_dev,
            expected_ino,
            expected_mtime,
            expected_ctime,
            expected_nlink,
        ):
            raise SafetyError("dosya seçildikten sonra değişmiş veya değiştirilmiş")
        if candidate.st_nlink != 1:
            raise SafetyError("dosya artık tek bağlantılı değil")

        keeper_info = None
        keeper_name = None
        if keeper:
            keeper_parent, keeper_name, keeper_fd, keeper_info = open_regular_at_home(
                root_fd, home, keeper
            )
            if candidate.st_size != keeper_info.st_size or not equal_contents(
                candidate_fd, keeper_fd
            ):
                raise SafetyError("aday dosya tutulan dosyayla artık aynı değil")

        if not unchanged(candidate_fd, candidate):
            raise SafetyError("dosya karşılaştırma sırasında değişmiş")
        if keeper_fd is not None and not unchanged(keeper_fd, keeper_info):
            raise SafetyError("tutulan dosya karşılaştırma sırasında değişmiş")
        if not same_file_at_name(candidate_parent, candidate_name, candidate):
            raise SafetyError("dosya yolu silme öncesinde değiştirilmiş")
        if keeper_fd is not None and not same_file_at_name(
            keeper_parent, keeper_name, keeper_info
        ):
            raise SafetyError("tutulan dosyanın yolu silme öncesinde değiştirilmiş")

        os.unlink(candidate_name, dir_fd=candidate_parent)
        return 0
    finally:
        if keeper_fd is not None:
            os.close(keeper_fd)
        if keeper_parent is not None:
            os.close(keeper_parent)
        if candidate_fd is not None:
            os.close(candidate_fd)
        if candidate_parent is not None:
            os.close(candidate_parent)
        os.close(root_fd)


def main(argv):
    try:
        if len(argv) == 4 and argv[1] == "snapshot":
            return snapshot(argv[2], argv[3])
        if len(argv) in (12, 13) and argv[1] == "delete":
            expected = tuple(int(value) for value in argv[4:12])
            return remove(argv[2], argv[3], expected, argv[12] if len(argv) == 13 else None)
        raise SafetyError("kullanım: snapshot HOME DOSYA veya delete HOME DOSYA ÖZET [TUTULAN]")
    except (OSError, ValueError, SafetyError) as error:
        print(f"Silinmedi: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
