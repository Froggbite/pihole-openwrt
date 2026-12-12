// SPDX-License-Identifier: EUPL-1.2
#include <errno.h>
#include <fcntl.h>
#include <grp.h>
#include <pwd.h>
#include <stdbool.h>
#include <stdio.h>
#include <string.h>
#include <sys/prctl.h>
#include <sys/stat.h>
#include <unistd.h>

/* Check the opened directory, so ownership changes never follow a symlink. */
static int checked_directory(int parent, const char *name, uid_t owner,
                             gid_t group, mode_t mode, bool create)
{
	bool created = false;
	if (create) {
		if (mkdirat(parent, name, mode) == 0)
			created = true;
		else if (errno != EEXIST)
			goto failed;
	}

	int fd = openat(parent, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC);
	if (fd < 0)
		goto failed;

	struct stat st;
	if (fstat(fd, &st) != 0)
		goto failed_fd;

	if (created) {
		if (st.st_uid != 0) {
			errno = EPERM;
			goto failed_fd;
		}
		if (fchown(fd, owner, group) != 0 || fchmod(fd, mode) != 0)
			goto failed_fd;
	} else if (st.st_uid != owner ||
	           (owner != 0 && st.st_gid != group) ||
	           ((st.st_mode & 0022) != 0 &&
	            (!(mode & S_ISVTX) || !(st.st_mode & S_ISVTX)))) {
		errno = EPERM;
		goto failed_fd;
	}

	return fd;

failed_fd:
	{
		int error = errno;
		close(fd);
		errno = error;
	}
failed:
	fprintf(stderr, "Unsafe or unavailable Pi-hole directory %s: %s\n", name, strerror(errno));
	return -1;
}

/* OpenWrt's preinit links /dev/shm to /tmp/shm. Validate only that
 * exact link and check the target through the already validated /tmp fd. */
static int checked_shared_memory(int dev, int tmp)
{
	const char expected[] = "/tmp/shm";
	char target[sizeof(expected)];
	const ssize_t length = readlinkat(dev, "shm", target, sizeof(target));
	if (length < 0 && (errno == EINVAL || errno == ENOENT))
		return checked_directory(dev, "shm", 0, 0, 01777, true);
	if (length == sizeof(expected) - 1 &&
	    memcmp(target, expected, sizeof(expected) - 1) == 0)
		return checked_directory(tmp, "shm", 0, 0, 01777, false);

	fputs("Unexpected shared-memory path at /dev/shm.\n", stderr);
	return -1;
}

static int prepare_directories(uid_t uid, gid_t gid)
{
	const int etc = checked_directory(AT_FDCWD, "/etc", 0, 0, 0755, false);
	const int tmp = checked_directory(AT_FDCWD, "/tmp", 0, 0, 01777, false);
	const int dev = checked_directory(AT_FDCWD, "/dev", 0, 0, 0755, false);
	if (etc < 0 || tmp < 0 || dev < 0)
		return 1;

	const int log = checked_directory(tmp, "log", 0, 0, 0755, true);
	const int run = checked_directory(tmp, "run", 0, 0, 0755, true);
	const int shm = checked_shared_memory(dev, tmp);
	if (log < 0 || run < 0 || shm < 0)
		return 1;

	const int state = checked_directory(etc, "pihole", uid, gid, 0750, true);
	const int logs = checked_directory(log, "pihole", uid, gid, 0750, true);
	const int runtime = checked_directory(run, "pihole", uid, gid, 0750, true);
	return state < 0 || logs < 0 || runtime < 0;
}

static int block_new_privileges(void)
{
	if (prctl(PR_SET_NO_NEW_PRIVS, 1, 0, 0, 0) == 0)
		return 0;
	perror("Cannot prevent new privileges for Pi-hole");
	return 1;
}

int main(int argc, char **argv)
{
	const bool prepare = argc == 2 && strcmp(argv[1], "--prepare-dirs") == 0;
	const bool daemon = argc == 2 && strcmp(argv[1], "--run-daemon") == 0;
	if (!daemon && (geteuid() != 0 || (!prepare && (argc < 2 || argv[1][0] != '/')))) {
		fprintf(stderr, "Usage (as root): pihole-user /absolute/program [args...]\n");
		return 2;
	}

	const struct passwd *account = getpwnam("pihole");
	if (account == NULL || account->pw_uid == 0 || account->pw_gid == 0) {
		fprintf(stderr, "Pi-hole requires a dedicated non-root service account\n");
		return 1;
	}

	if (daemon) {
		if (geteuid() != account->pw_uid || getegid() != account->pw_gid) {
			fputs("Pi-hole daemon must start as the dedicated service account\n", stderr);
			return 1;
		}
		if (block_new_privileges() != 0)
			return 1;
		execl("/usr/bin/pihole-FTL", "pihole-FTL", "no-daemon", (char *)NULL);
		perror("Cannot start Pi-hole FTL");
		return 1;
	}

	if (prepare)
		return prepare_directories(account->pw_uid, account->pw_gid);

	if (setgroups(0, NULL) != 0 ||
	    setgid(account->pw_gid) != 0 ||
	    setuid(account->pw_uid) != 0) {
		perror("Cannot enter the restricted pihole service account");
		return 1;
	}

	if (block_new_privileges() != 0)
		return 1;

	execv(argv[1], argv + 1);
	perror("Cannot run command as pihole");
	return 1;
}
