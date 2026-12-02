#!/usr/bin/env python3
import hashlib
import os
import stat
import sys
import tempfile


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


def open_directory_parent(path, create=False):
    """Verilen yolun üst dizinini bileşen bileşen ve O_NOFOLLOW ile açar.

    open_parent_at_home ile aynı yaklaşım: her ara bileşen sembolik bağ
    olmadan (O_NOFOLLOW) açılır; eksik bileşenler create=True ise oluşturulur.
    Ara bileşende sembolik bağ takası algılanırsa hata yükseltir.
    Dönen değer: (üst_dizin_fd, son_bileşen_adı).
    """
    path = os.path.abspath(path)
    components = [part for part in path.split(os.sep) if part]
    if not components:
        return os.open(
            "/", os.O_RDONLY | os.O_DIRECTORY | os.O_CLOEXEC
        ), ""
    current_fd = os.open("/", os.O_RDONLY | os.O_DIRECTORY | os.O_CLOEXEC)
    try:
        for component in components[:-1]:
            flags = os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW | os.O_CLOEXEC
            try:
                next_fd = os.open(component, flags, dir_fd=current_fd)
            except FileNotFoundError:
                if not create:
                    raise
                os.mkdir(component, 0o777, dir_fd=current_fd)
                next_fd = os.open(component, flags, dir_fd=current_fd)
            info = os.fstat(next_fd)
            if not stat.S_ISDIR(info.st_mode):
                os.close(next_fd)
                raise SafetyError("geçersiz dizin bileşeni")
            os.close(current_fd)
            current_fd = next_fd
        return current_fd, components[-1]
    except BaseException:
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


def _fsync_dir(path):
    try:
        fd = os.open(path, os.O_RDONLY | os.O_DIRECTORY | os.O_CLOEXEC)
    except OSError:
        return
    try:
        os.fsync(fd)
    except OSError:
        pass
    finally:
        os.close(fd)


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


def _verify(home, path, expected, keeper=None):
    """Güvenlik doğrulamasını yapar; dosyalar açıkken döner.

    Dönen değer: (root_fd, candidate_parent, candidate_name, candidate_fd,
    candidate_info, keeper_parent, keeper_name, keeper_fd, keeper_info).
    Çağıran bu tanımlayıcıların hepsini kapatmakla sorumludur.
    """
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
    candidate_name = None
    keeper_name = None
    candidate_info = None
    keeper_info = None
    try:
        root_info = os.fstat(root_fd)
        if (root_info.st_dev, root_info.st_ino) != (expected_root_dev, expected_root_ino):
            raise SafetyError("HOME dizini seçildikten sonra değiştirilmiş")
        candidate_parent, candidate_name, candidate_fd, candidate_info = open_regular_at_home(
            root_fd, home, path
        )
        snapshot_values = (
            candidate_info.st_size,
            candidate_info.st_dev,
            candidate_info.st_ino,
            candidate_info.st_mtime_ns,
            candidate_info.st_ctime_ns,
            candidate_info.st_nlink,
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
        if candidate_info.st_nlink != 1:
            raise SafetyError("dosya artık tek bağlantılı değil")

        if keeper:
            keeper_parent, keeper_name, keeper_fd, keeper_info = open_regular_at_home(
                root_fd, home, keeper
            )
            if candidate_info.st_size != keeper_info.st_size or not equal_contents(
                candidate_fd, keeper_fd
            ):
                raise SafetyError("aday dosya tutulan dosyayla artık aynı değil")

        if not unchanged(candidate_fd, candidate_info):
            raise SafetyError("dosya karşılaştırma sırasında değişmiş")
        if keeper_fd is not None and not unchanged(keeper_fd, keeper_info):
            raise SafetyError("tutulan dosya karşılaştırma sırasında değişmiş")
        if not same_file_at_name(candidate_parent, candidate_name, candidate_info):
            raise SafetyError("dosya yolu silme öncesinde değiştirilmiş")
        if keeper_fd is not None and not same_file_at_name(
            keeper_parent, keeper_name, keeper_info
        ):
            raise SafetyError("tutulan dosyanın yolu silme öncesinde değiştirilmiş")

        return (
            root_fd, candidate_parent, candidate_name, candidate_fd, candidate_info,
            keeper_parent, keeper_name, keeper_fd, keeper_info,
        )
    except BaseException:
        if keeper_fd is not None:
            os.close(keeper_fd)
        if keeper_parent is not None:
            os.close(keeper_parent)
        if candidate_fd is not None:
            os.close(candidate_fd)
        if candidate_parent is not None:
            os.close(candidate_parent)
        os.close(root_fd)
        raise


def remove(home, path, expected, keeper=None):
    (
        root_fd, candidate_parent, candidate_name, candidate_fd, candidate_info,
        keeper_parent, keeper_name, keeper_fd, keeper_info,
    ) = _verify(home, path, expected, keeper)
    try:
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


def trash(home, path, expected, quarantine_root, keeper=None):
    (
        root_fd, candidate_parent, candidate_name, candidate_fd, candidate_info,
        keeper_parent, keeper_name, keeper_fd, keeper_info,
    ) = _verify(home, path, expected, keeper)
    try:
        home_abs = os.path.abspath(home)
        target_abs = os.path.abspath(path)
        relative = os.path.relpath(target_abs, home_abs)
        parts = relative.split(os.sep)
        if relative == "." or any(part in ("", ".", "..") for part in parts):
            raise SafetyError("geçersiz HOME alt yolu")

        # Çöp kutusu kökünü sembolik bağ yarışına karşı sabitle: ara
        # bileşenler de O_NOFOLLOW ile bileşen bileşen doğrulanır; böylece
        # ara dizindeki sembolik bağ takası takip edilmez.
        try:
            quarantine_parent_fd, quarantine_name = open_directory_parent(
                quarantine_root, create=True
            )
        except (OSError, SafetyError):
            raise SafetyError("çöp kutusu dizini oluşturulamadı")
        try:
            try:
                quarantine_fd = os.open(
                    quarantine_name,
                    os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW | os.O_CLOEXEC,
                    dir_fd=quarantine_parent_fd,
                )
            except FileNotFoundError:
                os.mkdir(quarantine_name, 0o777, dir_fd=quarantine_parent_fd)
                quarantine_fd = os.open(
                    quarantine_name,
                    os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW | os.O_CLOEXEC,
                    dir_fd=quarantine_parent_fd,
                )
        except OSError:
            raise SafetyError("çöp kutusu dizini açılamadı")
        try:
            quarantine_info = os.fstat(quarantine_fd)
            if not stat.S_ISDIR(quarantine_info.st_mode):
                raise SafetyError("çöp kutusu dizini geçerli değil")
        finally:
            os.close(quarantine_fd)
            os.close(quarantine_parent_fd)

        dest = os.path.join(quarantine_root, relative)
        dest_parent = os.path.dirname(dest) or "."
        # Hedef üst dizini de ara bileşenler O_NOFOLLOW ile doğrulanarak açılır.
        try:
            dest_parent_parent_fd, dest_parent_name = open_directory_parent(
                dest_parent, create=True
            )
        except (OSError, SafetyError):
            raise SafetyError("çöp kutusu hedef dizini oluşturulamadı")
        try:
            try:
                dest_parent_fd = os.open(
                    dest_parent_name,
                    os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW | os.O_CLOEXEC,
                    dir_fd=dest_parent_parent_fd,
                )
            except FileNotFoundError:
                os.mkdir(
                    dest_parent_name, 0o777, dir_fd=dest_parent_parent_fd
                )
                dest_parent_fd = os.open(
                    dest_parent_name,
                    os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW | os.O_CLOEXEC,
                    dir_fd=dest_parent_parent_fd,
                )
        except OSError:
            os.close(dest_parent_parent_fd)
            raise SafetyError("çöp kutusu hedef dizini açılamadı")
        os.close(dest_parent_fd)
        os.close(dest_parent_parent_fd)

        if os.path.lexists(dest):
            base, ext = os.path.splitext(dest)
            index = 1
            while os.path.lexists(f"{base}.{index}{ext}"):
                index += 1
            dest = f"{base}.{index}{ext}"

        # Geçici dosya adı O_EXCL ile atomik biçimde ayrılır; böylece aynı ada
        # sonradan yerleştirilmiş bir sembolik bağ takip edilmez.
        temp = None
        temp_fd = None
        temp_index = 0
        while True:
            candidate_temp = dest + ".part" if temp_index == 0 else f"{dest}.part.{temp_index}"
            try:
                temp_fd = os.open(
                    candidate_temp,
                    os.O_WRONLY | os.O_CREAT | os.O_EXCL | os.O_NOFOLLOW | os.O_CLOEXEC,
                    0o600,
                )
            except FileExistsError:
                temp_index += 1
                continue
            temp = candidate_temp
            break

        # Çöp kutusu her zaman kopyalama ile çalışır; böylece kaynak ve hedef
        # farklı dosya sistemlerinde olsa bile yarım kalmış taşıma oluşmaz.
        # Önce geçici dosyaya yazılır, doğrulanır, sonra atomik olarak yerine
        # konur; kaynak yalnızca bu noktadan sonra silinir.
        hasher = hashlib.sha256()
        os.lseek(candidate_fd, 0, os.SEEK_SET)
        try:
            with os.fdopen(temp_fd, "wb") as out:
                temp_fd = None
                while True:
                    chunk = os.read(candidate_fd, 65536)
                    if not chunk:
                        break
                    hasher.update(chunk)
                    out.write(chunk)
                out.flush()
                os.fsync(out.fileno())
            content_hash = hasher.hexdigest()
            os.chmod(temp, candidate_info.st_mode & 0o7777)
            if _sha256_file(temp) != content_hash:
                raise SafetyError("çöp kutusuna kopyalama doğrulanamadı")
            os.utime(temp, ns=(candidate_info.st_mtime_ns, candidate_info.st_mtime_ns))
            _fsync_dir(os.path.dirname(dest) or ".")
            os.replace(temp, dest)
            temp = None
        except BaseException:
            if temp_fd is not None:
                try:
                    os.close(temp_fd)
                except OSError:
                    pass
                temp_fd = None
            if temp is not None:
                try:
                    os.unlink(temp)
                except FileNotFoundError:
                    pass
            raise

        dest_info = os.stat(dest)
        if dest_info.st_size != candidate_info.st_size:
            try:
                os.unlink(dest)
            except OSError:
                pass
            raise SafetyError("çöp kutusuna kopyalama doğrulanamadı")
        if _sha256_file(dest) != content_hash:
            try:
                os.unlink(dest)
            except OSError:
                pass
            raise SafetyError("çöp kutusuna kopyalama doğrulanamadı")

        try:
            os.unlink(candidate_name, dir_fd=candidate_parent)
        except OSError:
            # Kopya korunur; kullanıcı veri kaybı yaşamaz.
            raise SafetyError("kaynak dosya çöp kutusuna taşındıktan sonra silinemedi (kopya korundu)")

        manifest = os.path.join(quarantine_root, "manifest.tsv")
        root_stat = os.fstat(root_fd)
        with open(manifest, "a", encoding="utf-8") as manifest_file:
            manifest_file.write(
                "\t".join(
                    str(value)
                    for value in (
                        target_abs,
                        dest,
                        candidate_info.st_size,
                        candidate_info.st_mtime_ns,
                        candidate_info.st_ctime_ns,
                        dest_info.st_dev,
                        dest_info.st_ino,
                        root_stat.st_dev,
                        root_stat.st_ino,
                        content_hash,
                    )
                )
                + "\n"
            )
            manifest_file.flush()
            os.fsync(manifest_file.fileno())
        _fsync_dir(quarantine_root)

        print(dest)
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


def _sha256_file(path):
    hasher = hashlib.sha256()
    with open(path, "rb") as source:
        while True:
            chunk = source.read(65536)
            if not chunk:
                break
            hasher.update(chunk)
    return hasher.hexdigest()


def restore(home, session_dir):
    home_abs = os.path.abspath(home)
    home, root_fd = open_home(home)
    try:
        root_info = os.fstat(root_fd)
        manifest = os.path.join(session_dir, "manifest.tsv")
        if not os.path.isfile(manifest):
            print("Manifest bulunamadı: " + manifest, file=sys.stderr)
            return 1
        restored = 0
        skipped = 0
        failed = 0
        with open(manifest, encoding="utf-8") as manifest_file:
            for raw_line in manifest_file:
                line = raw_line.rstrip("\n")
                if not line:
                    continue
                fields = line.split("\t")
                if len(fields) not in (9, 10):
                    print("Geçersiz manifest satırı, atlandı.", file=sys.stderr)
                    failed += 1
                    continue
                original_path, quarantine_path = fields[0], fields[1]
                try:
                    expected_size = int(fields[2])
                    expected_mtime = int(fields[3])
                    expected_ctime = int(fields[4])
                    expected_dev = int(fields[5])
                    expected_ino = int(fields[6])
                    expected_root_dev = int(fields[7])
                    expected_root_ino = int(fields[8])
                except ValueError:
                    print("Geçersiz manifest satırı, atlandı.", file=sys.stderr)
                    failed += 1
                    continue
                expected_hash = fields[9] if len(fields) == 10 else None

                if (root_info.st_dev, root_info.st_ino) != (expected_root_dev, expected_root_ino):
                    print("Farklı ev dizini, atlandı: " + original_path, file=sys.stderr)
                    skipped += 1
                    continue
                if os.path.commonpath((home_abs, os.path.abspath(original_path))) != home_abs:
                    print("Ev dizini dışında, atlandı: " + original_path, file=sys.stderr)
                    skipped += 1
                    continue
                # Çöp kutusu dosyasını sembolik bağ takip etmeden aç ve sabitle.
                try:
                    quarantine_fd = os.open(
                        quarantine_path, os.O_RDONLY | os.O_NOFOLLOW | os.O_CLOEXEC
                    )
                except OSError:
                    print("Çöp kutusunda yok, atlandı: " + original_path, file=sys.stderr)
                    skipped += 1
                    continue
                try:
                    quarantined = os.fstat(quarantine_fd)
                    if not stat.S_ISREG(quarantined.st_mode):
                        raise OSError("not regular")
                except OSError:
                    print("Çöp kutusu dosyası okunamadı: " + original_path, file=sys.stderr)
                    skipped += 1
                    os.close(quarantine_fd)
                    continue
                os.close(quarantine_fd)
                if (
                    quarantined.st_size != expected_size
                    or quarantined.st_mtime_ns != expected_mtime
                    or quarantined.st_dev != expected_dev
                    or quarantined.st_ino != expected_ino
                ):
                    print("Çöp kutusu dosyası değişmiş, atlandı: " + original_path, file=sys.stderr)
                    skipped += 1
                    continue
                try:
                    quarantine_hash = _sha256_file(quarantine_path)
                except OSError:
                    print("Çöp kutusu dosyası okunamadı: " + original_path, file=sys.stderr)
                    skipped += 1
                    continue
                if expected_hash is not None and quarantine_hash != expected_hash:
                    print("Çöp kutusu dosyası hash'i değişmiş, atlandı: " + original_path, file=sys.stderr)
                    skipped += 1
                    continue
                if os.path.lexists(original_path):
                    print("Hedef zaten var, atlandı: " + original_path, file=sys.stderr)
                    skipped += 1
                    continue

                # Geri alma her zaman hedef dizinde geçici bir dosya oluşturup
                # doğruladıktan sonra atomik os.replace ile yapar. Böylece çöp
                # kutusu farklı bir dosya sisteminde olsa bile hedefte yarım
                # dosya kalmaz; hata olursa çöp kutusu kopyası korunur.
                parent = os.path.dirname(original_path) or "."
                temp_path = None
                fd = -1
                try:
                    os.makedirs(parent, exist_ok=True)
                    fd, temp_path = tempfile.mkstemp(
                        prefix=".guvenli-temizlik-restore.", dir=parent
                    )
                    # Geçici dosyayı yeniden yola göre açmak yerine mkstemp'in
                    # verdiği tanımlayıcıyı kullan; böylece aradaki sembolik bağ
                    # takası dosya tanıtıcısını etkileyemez.
                    try:
                        with os.fdopen(fd, "wb") as target:
                            fd = -1
                            with open(quarantine_path, "rb") as source:
                                while True:
                                    chunk = source.read(65536)
                                    if not chunk:
                                        break
                                    target.write(chunk)
                            target.flush()
                            os.fsync(target.fileno())
                    except BaseException:
                        if fd != -1:
                            try:
                                os.close(fd)
                            except OSError:
                                pass
                        raise
                    temp_info = os.stat(temp_path)
                    if temp_info.st_size != expected_size:
                        raise SafetyError("geri alma kopyası doğrulanamadı")
                    if _sha256_file(temp_path) != quarantine_hash:
                        raise SafetyError("geri alma kopyası doğrulanamadı")
                    os.chmod(temp_path, quarantined.st_mode & 0o7777)
                    os.utime(temp_path, ns=(expected_mtime, expected_mtime))
                    _fsync_dir(parent)
                    os.replace(temp_path, original_path)
                    temp_path = None
                    try:
                        os.unlink(quarantine_path)
                    except OSError as error:
                        print(
                            "Çöp kutusu kopyası silinemedi, geri alma tamamlandı: "
                            + original_path + " (" + str(error) + ")",
                            file=sys.stderr,
                        )
                    print("Geri alındı: " + original_path)
                    restored += 1
                except (OSError, ValueError, SafetyError) as error:
                    if temp_path is not None:
                        try:
                            os.unlink(temp_path)
                        except FileNotFoundError:
                            pass
                    print("Geri alınamadı: " + original_path + " (" + str(error) + ")", file=sys.stderr)
                    failed += 1
                    continue
        print("Geri alınan: %d, atlanan: %d, başarısız: %d" % (restored, skipped, failed))
        return 0 if failed == 0 else 1
    finally:
        os.close(root_fd)


def main(argv):
    try:
        if len(argv) == 4 and argv[1] == "snapshot":
            return snapshot(argv[2], argv[3])
        if len(argv) in (12, 13) and argv[1] == "delete":
            expected = tuple(int(value) for value in argv[4:12])
            return remove(argv[2], argv[3], expected, argv[12] if len(argv) == 13 else None)
        if len(argv) in (13, 14) and argv[1] == "trash":
            expected = tuple(int(value) for value in argv[4:12])
            return trash(
                argv[2], argv[3], expected, argv[12],
                argv[13] if len(argv) == 14 else None,
            )
        if len(argv) == 4 and argv[1] == "restore":
            return restore(argv[2], argv[3])
        raise SafetyError("kullanım: snapshot HOME DOSYA | delete HOME DOSYA ÖZET [TUTULAN] | trash HOME DOSYA ÖZET DİZİN [TUTULAN] | restore HOME DİZİN")
    except (OSError, ValueError, SafetyError) as error:
        print(f"Silinmedi: {error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main(sys.argv))
