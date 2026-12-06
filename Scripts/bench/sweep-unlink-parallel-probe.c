#define _DARWIN_C_SOURCE 1

#include <dirent.h>
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#include <stdatomic.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <stdbool.h>
#include <sys/stat.h>
#include <time.h>
#include <unistd.h>

#define MAX_THREADS 1024
#define CREATE_CHUNK_BYTES 65536

typedef struct {
    int root_fd;
    char **directory_names;
    size_t directory_count;
    atomic_size_t next_directory;
    atomic_uint_fast64_t removed_files;
    atomic_size_t removed_directories;
    atomic_bool failed;
    pthread_mutex_t error_lock;
    char error_message[512];
} delete_context;

typedef struct {
    delete_context *context;
} worker_argument;

static void usage(const char *program) {
    fprintf(stderr,
            "usage:\n"
            "  %s create ROOT DIRECTORY_COUNT FILES_PER_DIRECTORY BYTES_PER_FILE\n"
            "  %s delete ROOT THREAD_COUNT\n",
            program, program);
}

static int parse_size(const char *text, size_t *value) {
    char *end = NULL;
    unsigned long long parsed;

    if (text == NULL || text[0] == '\0' || text[0] == '-') {
        return -1;
    }
    errno = 0;
    parsed = strtoull(text, &end, 10);
    if (errno != 0 || end == text || *end != '\0' || parsed == 0 ||
        parsed > (unsigned long long)SIZE_MAX) {
        return -1;
    }
    *value = (size_t)parsed;
    return 0;
}

static int write_all(int fd, const unsigned char *bytes, size_t length) {
    size_t offset = 0;

    while (offset < length) {
        ssize_t written = write(fd, bytes + offset, length - offset);
        if (written < 0) {
            if (errno == EINTR) {
                continue;
            }
            return -1;
        }
        if (written == 0) {
            errno = EIO;
            return -1;
        }
        offset += (size_t)written;
    }
    return 0;
}

static int create_fixture(const char *root,
                          size_t directory_count,
                          size_t files_per_directory,
                          size_t bytes_per_file) {
    unsigned char *zeroes = NULL;
    size_t chunk_size = bytes_per_file < CREATE_CHUNK_BYTES
                            ? bytes_per_file
                            : CREATE_CHUNK_BYTES;
    int root_fd = -1;
    int result = -1;
    size_t created_files = 0;

    zeroes = calloc(chunk_size, 1);
    if (zeroes == NULL) {
        perror("calloc");
        return -1;
    }
    if (mkdir(root, 0700) != 0) {
        fprintf(stderr, "mkdir %s: %s\n", root, strerror(errno));
        free(zeroes);
        return -1;
    }
    root_fd = open(root, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW);
    if (root_fd < 0) {
        fprintf(stderr, "open %s: %s\n", root, strerror(errno));
        goto cleanup;
    }

    for (size_t directory_index = 0; directory_index < directory_count;
         ++directory_index) {
        char directory_name[64];
        int directory_fd = -1;

        if (snprintf(directory_name, sizeof(directory_name), "d%08zu",
                     directory_index) >= (int)sizeof(directory_name)) {
            fprintf(stderr, "directory name is too long\n");
            goto cleanup;
        }
        if (mkdirat(root_fd, directory_name, 0700) != 0) {
            fprintf(stderr, "mkdirat %s: %s\n", directory_name,
                    strerror(errno));
            goto cleanup;
        }
        directory_fd = openat(root_fd, directory_name,
                              O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW);
        if (directory_fd < 0) {
            fprintf(stderr, "openat %s: %s\n", directory_name,
                    strerror(errno));
            goto cleanup;
        }

        for (size_t file_index = 0; file_index < files_per_directory;
             ++file_index) {
            char file_name[64];
            int file_fd = -1;
            size_t remaining = bytes_per_file;

            if (snprintf(file_name, sizeof(file_name), "f%08zu.bin",
                         file_index) >= (int)sizeof(file_name)) {
                fprintf(stderr, "file name is too long\n");
                close(directory_fd);
                goto cleanup;
            }
            file_fd = openat(directory_fd, file_name,
                             O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC |
                                 O_NOFOLLOW,
                             0600);
            if (file_fd < 0) {
                fprintf(stderr, "openat %s/%s: %s\n", directory_name,
                        file_name, strerror(errno));
                close(directory_fd);
                goto cleanup;
            }

            while (remaining > 0) {
                size_t amount = remaining < chunk_size ? remaining : chunk_size;
                if (write_all(file_fd, zeroes, amount) != 0) {
                    int saved_errno = errno;
                    fprintf(stderr, "write %s/%s: %s\n", directory_name,
                            file_name, strerror(saved_errno));
                    close(file_fd);
                    close(directory_fd);
                    errno = saved_errno;
                    goto cleanup;
                }
                remaining -= amount;
            }
            if (close(file_fd) != 0) {
                fprintf(stderr, "close %s/%s: %s\n", directory_name,
                        file_name, strerror(errno));
                close(directory_fd);
                goto cleanup;
            }
            ++created_files;
        }
        if (close(directory_fd) != 0) {
            fprintf(stderr, "close %s: %s\n", directory_name,
                    strerror(errno));
            goto cleanup;
        }
    }

    printf("created_dirs=%zu created_files=%zu bytes_each=%zu\n",
           directory_count, created_files, bytes_per_file);
    result = 0;

cleanup:
    if (root_fd >= 0) {
        close(root_fd);
    }
    free(zeroes);
    return result;
}

static void record_error(delete_context *context, const char *operation,
                         const char *name, int error_number) {
    bool expected = false;

    if (atomic_compare_exchange_strong(&context->failed, &expected, true)) {
        pthread_mutex_lock(&context->error_lock);
        if (name != NULL) {
            snprintf(context->error_message, sizeof(context->error_message),
                     "%s %s: %s", operation, name, strerror(error_number));
        } else {
            snprintf(context->error_message, sizeof(context->error_message),
                     "%s: %s", operation, strerror(error_number));
        }
        pthread_mutex_unlock(&context->error_lock);
    }
}

static int remove_one_directory(delete_context *context,
                                const char *directory_name) {
    int directory_fd = -1;
    DIR *entries = NULL;
    int result = -1;
    uint64_t local_file_count = 0;

    directory_fd = openat(context->root_fd, directory_name,
                          O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW);
    if (directory_fd < 0) {
        record_error(context, "openat", directory_name, errno);
        return -1;
    }
    entries = fdopendir(dup(directory_fd));
    if (entries == NULL) {
        record_error(context, "fdopendir", directory_name, errno);
        close(directory_fd);
        return -1;
    }

    for (;;) {
        struct dirent *entry;
        struct stat status;

        errno = 0;
        entry = readdir(entries);
        if (entry == NULL) {
            if (errno != 0) {
                record_error(context, "readdir", directory_name, errno);
                goto cleanup;
            }
            break;
        }
        if (strcmp(entry->d_name, ".") == 0 ||
            strcmp(entry->d_name, "..") == 0) {
            continue;
        }
        if (fstatat(directory_fd, entry->d_name, &status,
                    AT_SYMLINK_NOFOLLOW) != 0) {
            record_error(context, "fstatat", entry->d_name, errno);
            goto cleanup;
        }
        if (!S_ISREG(status.st_mode)) {
            record_error(context, "unexpected non-regular entry",
                         entry->d_name, EINVAL);
            goto cleanup;
        }
        if (unlinkat(directory_fd, entry->d_name, 0) != 0) {
            record_error(context, "unlinkat", entry->d_name, errno);
            goto cleanup;
        }
        ++local_file_count;
    }

    atomic_fetch_add(&context->removed_files, local_file_count);
    result = 0;

cleanup:
    if (closedir(entries) != 0 && result == 0) {
        record_error(context, "closedir", directory_name, errno);
        result = -1;
    }
    if (close(directory_fd) != 0 && result == 0) {
        record_error(context, "close", directory_name, errno);
        result = -1;
    }
    if (result != 0) {
        return -1;
    }
    if (unlinkat(context->root_fd, directory_name, AT_REMOVEDIR) != 0) {
        record_error(context, "unlinkat directory", directory_name, errno);
        return -1;
    }
    atomic_fetch_add(&context->removed_directories, 1);
    return 0;
}

static void *delete_worker(void *opaque) {
    worker_argument *argument = opaque;
    delete_context *context = argument->context;

    while (!atomic_load(&context->failed)) {
        size_t directory_index =
            atomic_fetch_add(&context->next_directory, 1);
        if (directory_index >= context->directory_count) {
            break;
        }
        (void)remove_one_directory(context,
                                   context->directory_names[directory_index]);
    }
    return NULL;
}

static int append_directory(char ***names, size_t *count, size_t *capacity,
                            const char *name) {
    char **resized;
    char *copy;

    if (*count == *capacity) {
        size_t new_capacity = *capacity == 0 ? 32 : *capacity * 2;
        if (new_capacity < *capacity ||
            new_capacity > SIZE_MAX / sizeof(**names)) {
            errno = EOVERFLOW;
            return -1;
        }
        resized = realloc(*names, new_capacity * sizeof(**names));
        if (resized == NULL) {
            return -1;
        }
        *names = resized;
        *capacity = new_capacity;
    }
    copy = strdup(name);
    if (copy == NULL) {
        return -1;
    }
    (*names)[(*count)++] = copy;
    return 0;
}

static void free_directory_names(char **names, size_t count) {
    for (size_t index = 0; index < count; ++index) {
        free(names[index]);
    }
    free(names);
}

static int read_directory_names(int root_fd, char ***names_out,
                                size_t *count_out) {
    DIR *entries = NULL;
    char **names = NULL;
    size_t count = 0;
    size_t capacity = 0;
    int result = -1;

    entries = fdopendir(dup(root_fd));
    if (entries == NULL) {
        perror("fdopendir root");
        return -1;
    }
    for (;;) {
        struct dirent *entry;
        struct stat status;

        errno = 0;
        entry = readdir(entries);
        if (entry == NULL) {
            if (errno != 0) {
                perror("readdir root");
                goto cleanup;
            }
            break;
        }
        if (strcmp(entry->d_name, ".") == 0 ||
            strcmp(entry->d_name, "..") == 0) {
            continue;
        }
        if (fstatat(root_fd, entry->d_name, &status,
                    AT_SYMLINK_NOFOLLOW) != 0) {
            fprintf(stderr, "fstatat root entry %s: %s\n", entry->d_name,
                    strerror(errno));
            goto cleanup;
        }
        if (!S_ISDIR(status.st_mode)) {
            fprintf(stderr, "unexpected non-directory root entry: %s\n",
                    entry->d_name);
            errno = EINVAL;
            goto cleanup;
        }
        if (append_directory(&names, &count, &capacity, entry->d_name) != 0) {
            fprintf(stderr, "record directory %s: %s\n", entry->d_name,
                    strerror(errno));
            goto cleanup;
        }
    }
    if (count == 0) {
        fprintf(stderr, "root contains no subdirectories\n");
        errno = ENOENT;
        goto cleanup;
    }
    *names_out = names;
    *count_out = count;
    names = NULL;
    count = 0;
    result = 0;

cleanup:
    if (closedir(entries) != 0 && result == 0) {
        perror("closedir root");
        result = -1;
    }
    free_directory_names(names, count);
    return result;
}

static double elapsed_milliseconds(const struct timespec *start,
                                   const struct timespec *end) {
    return ((double)(end->tv_sec - start->tv_sec) * 1000.0) +
           ((double)(end->tv_nsec - start->tv_nsec) / 1000000.0);
}

static int delete_fixture(const char *root, size_t thread_count) {
    delete_context context;
    worker_argument argument;
    pthread_t *threads = NULL;
    struct timespec start_time;
    struct timespec end_time;
    size_t started_threads = 0;
    int result = -1;

    memset(&context, 0, sizeof(context));
    context.root_fd = -1;
    atomic_init(&context.next_directory, 0);
    atomic_init(&context.removed_files, 0);
    atomic_init(&context.removed_directories, 0);
    atomic_init(&context.failed, false);
    if (pthread_mutex_init(&context.error_lock, NULL) != 0) {
        fprintf(stderr, "pthread_mutex_init failed\n");
        return -1;
    }
    context.root_fd = open(root, O_RDONLY | O_DIRECTORY | O_CLOEXEC | O_NOFOLLOW);
    if (context.root_fd < 0) {
        fprintf(stderr, "open root %s: %s\n", root, strerror(errno));
        goto cleanup;
    }
    if (read_directory_names(context.root_fd, &context.directory_names,
                             &context.directory_count) != 0) {
        goto cleanup;
    }
    threads = calloc(thread_count, sizeof(*threads));
    if (threads == NULL) {
        perror("calloc threads");
        goto cleanup;
    }
    argument.context = &context;

    if (clock_gettime(CLOCK_MONOTONIC, &start_time) != 0) {
        perror("clock_gettime");
        goto cleanup;
    }
    for (; started_threads < thread_count; ++started_threads) {
        int error_number = pthread_create(&threads[started_threads], NULL,
                                          delete_worker, &argument);
        if (error_number != 0) {
            record_error(&context, "pthread_create", NULL, error_number);
            break;
        }
    }
    for (size_t index = 0; index < started_threads; ++index) {
        int error_number = pthread_join(threads[index], NULL);
        if (error_number != 0) {
            record_error(&context, "pthread_join", NULL, error_number);
        }
    }
    if (started_threads != thread_count || atomic_load(&context.failed)) {
        fprintf(stderr, "delete failed: %s\n",
                context.error_message[0] != '\0' ? context.error_message
                                                  : "worker startup failed");
        goto cleanup;
    }
    if (atomic_load(&context.removed_directories) != context.directory_count) {
        fprintf(stderr, "delete failed: removed %zu of %zu directories\n",
                (size_t)atomic_load(&context.removed_directories),
                context.directory_count);
        goto cleanup;
    }
    if (close(context.root_fd) != 0) {
        context.root_fd = -1;
        fprintf(stderr, "close root: %s\n", strerror(errno));
        goto cleanup;
    }
    context.root_fd = -1;
    if (unlinkat(AT_FDCWD, root, AT_REMOVEDIR) != 0) {
        fprintf(stderr, "unlinkat root %s: %s\n", root, strerror(errno));
        goto cleanup;
    }
    if (clock_gettime(CLOCK_MONOTONIC, &end_time) != 0) {
        perror("clock_gettime");
        goto cleanup;
    }

    printf("elapsed_ms=%.3f files=%llu dirs=%zu threads=%zu\n",
           elapsed_milliseconds(&start_time, &end_time),
           (unsigned long long)atomic_load(&context.removed_files),
           (size_t)atomic_load(&context.removed_directories), thread_count);
    result = 0;

cleanup:
    if (context.root_fd >= 0) {
        close(context.root_fd);
    }
    free(threads);
    free_directory_names(context.directory_names, context.directory_count);
    pthread_mutex_destroy(&context.error_lock);
    return result;
}

int main(int argc, char **argv) {
    size_t first_value;
    size_t second_value;
    size_t third_value;

    if (argc == 6 && strcmp(argv[1], "create") == 0) {
        if (parse_size(argv[3], &first_value) != 0 ||
            parse_size(argv[4], &second_value) != 0 ||
            parse_size(argv[5], &third_value) != 0) {
            usage(argv[0]);
            return 2;
        }
        return create_fixture(argv[2], first_value, second_value,
                              third_value) == 0
                   ? 0
                   : 1;
    }
    if (argc == 4 && strcmp(argv[1], "delete") == 0) {
        if (parse_size(argv[3], &first_value) != 0 ||
            first_value > MAX_THREADS) {
            usage(argv[0]);
            return 2;
        }
        return delete_fixture(argv[2], first_value) == 0 ? 0 : 1;
    }
    usage(argv[0]);
    return 2;
}
