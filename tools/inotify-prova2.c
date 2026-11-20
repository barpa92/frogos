// Prova di IN_OPEN, IN_ACCESS (read, getdents) e IN_UNMOUNT.
// ./inotify-prova2 /tmp deve dare tools/inotify-prova2.txt (uscita di Linux); con un punto di
// montaggio come secondo argomento (es. /mnt /mnt, lanciato da fuori del disco) smonta il disco
// sorvegliato: IN_IGNORED del file cancellato, poi IN_UNMOUNT e IN_IGNORED per le altre.
// IN_OPEN, IN_ACCESS (read e getdents) e, con un punto di montaggio, IN_UNMOUNT
#define _GNU_SOURCE
#include <sys/inotify.h>
#include <sys/mount.h>
#include <sys/stat.h>
#include <dirent.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <errno.h>
static int fd;
static const char *nm(unsigned m){ static char b[256]; b[0]=0;
  const char *n[]={"ACCESS","MODIFY","ATTRIB","CLOSE_WRITE","CLOSE_NOWRITE","OPEN","MOVED_FROM","MOVED_TO","CREATE","DELETE","DELETE_SELF","MOVE_SELF"};
  for(int i=0;i<12;i++) if(m&(1u<<i)){strcat(b,n[i]);strcat(b," ");}
  if(m&IN_UNMOUNT)strcat(b,"UNMOUNT "); if(m&IN_IGNORED)strcat(b,"IGNORED "); if(m&IN_ISDIR)strcat(b,"ISDIR "); return b;}
static void drain(const char *dopo){ char buf[4096] __attribute__((aligned(8)));
  printf("-- %s\n",dopo);
  for(;;){ ssize_t r=read(fd,buf,sizeof buf); if(r<=0) break;
    for(char *q=buf;q<buf+r;){ struct inotify_event *e=(void*)q;
      printf("   wd=%d %s", e->wd, nm(e->mask)); if(e->len) printf(" nome=%s",e->name); printf("\n"); q+=sizeof *e+e->len; } } }
int main(int c,char**v){ char d[300],f[400]; snprintf(d,300,"%s/inot2.%d",v[1],getpid()); mkdir(d,0755); snprintf(f,400,"%s/x",d);
  int t=open(f,O_CREAT|O_WRONLY,0644); write(t,"abc",3); close(t);
  fd=inotify_init1(IN_NONBLOCK);
  int wd=inotify_add_watch(fd,d,IN_OPEN|IN_ACCESS|IN_CLOSE_NOWRITE); int wf=inotify_add_watch(fd,f,IN_OPEN|IN_ACCESS|IN_CLOSE_NOWRITE);
  printf("watch %d %d\n",wd,wf);
  char b[8]; t=open(f,O_RDONLY); drain("open"); read(t,b,2); read(t,b,2); read(t,b,2); drain("3 read (l'ultima a fine file)"); close(t); drain("close");
  DIR *dd=opendir(d); while(readdir(dd)); closedir(dd); drain("opendir+readdir+closedir");
  if(c>2){ unlink(f); int w3=inotify_add_watch(fd,v[2],IN_CREATE); (void)w3;
    printf("umount: %d %s\n", umount(v[2]), strerror(errno)); drain("umount"); return 0; }
  unlink(f); rmdir(d); return 0;}
