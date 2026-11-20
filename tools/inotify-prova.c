// Prova di inotify: stessa sequenza di operazioni su Linux e su Frog, stesse righe.
// gcc -O1 -static tools/inotify-prova.c -o inotify-prova; ./inotify-prova /tmp | grep -v "rm_watch di nuovo"
// deve dare tools/inotify-prova.txt (uscita di Linux 6.x), in /tmp (RAM) e su ext2.
// sequenza fissa di operazioni in una cartella; stampa gli eventi inotify
#include <sys/inotify.h>
#include <sys/ioctl.h>
#include <sys/stat.h>
#include <poll.h>
#include <fcntl.h>
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <errno.h>
#include <stdlib.h>
static int fd; static char d[256];
static const char *nm(unsigned m){ static char b[256]; b[0]=0;
  const char *n[]={"ACCESS","MODIFY","ATTRIB","CLOSE_WRITE","CLOSE_NOWRITE","OPEN","MOVED_FROM","MOVED_TO","CREATE","DELETE","DELETE_SELF","MOVE_SELF"};
  for(int i=0;i<12;i++) if(m&(1u<<i)){strcat(b,n[i]);strcat(b," ");}
  if(m&IN_IGNORED)strcat(b,"IGNORED "); if(m&IN_ISDIR)strcat(b,"ISDIR "); if(m&IN_Q_OVERFLOW)strcat(b,"OVERFLOW "); return b;}
static unsigned lastcookie;
static void drain(const char *dopo){ char buf[4096] __attribute__((aligned(8))); int n=0; ioctl(fd,FIONREAD,&n);
  struct pollfd p={fd,POLLIN,0}; int pr=poll(&p,1,0);
  printf("-- %s (FIONREAD>0: %d, poll: %d)\n",dopo,n>0,pr);
  for(;;){ ssize_t r=read(fd,buf,sizeof buf); if(r<0){ if(errno!=EAGAIN) printf("   read: %s\n",strerror(errno)); break;}
    for(char *q=buf;q<buf+r;){ struct inotify_event *e=(void*)q;
      printf("   wd=%d %s", e->wd, nm(e->mask)); if(e->len) printf(" nome=%s",e->name);
      if(e->cookie){ printf(" cookie=%s", lastcookie && e->cookie==lastcookie?"uguale":"nuovo"); lastcookie=e->cookie;} printf("\n");
      q+=sizeof *e+e->len; } } }
int main(int c,char**v){ snprintf(d,sizeof d,"%s/inot.%d",v[1],getpid()); mkdir(d,0755);
  fd=inotify_init1(IN_NONBLOCK|IN_CLOEXEC); if(fd<0){perror("init");return 1;}
  char f[300],g[300],s[300]; snprintf(f,300,"%s/a.txt",d); snprintf(g,300,"%s/b.txt",d); snprintf(s,300,"%s/sotto",d);
  int wd=inotify_add_watch(fd,d,IN_CREATE|IN_DELETE|IN_MODIFY|IN_CLOSE_WRITE|IN_ATTRIB|IN_MOVED_FROM|IN_MOVED_TO|IN_DELETE_SELF|IN_MOVE_SELF);
  printf("watch cartella: %d\n",wd);
  int t=open(f,O_CREAT|O_WRONLY,0644); drain("creat");
  write(t,"ciao",4); write(t,"ciao",4); drain("2 write"); close(t); drain("close");
  int wf=inotify_add_watch(fd,f,IN_ALL_EVENTS); printf("watch file: %d (stesso di prima? %s)\n",wf, wf==wd?"si":"no");
  chmod(f,0600); drain("chmod");
  rename(f,g); drain("rename");
  unlink(g); drain("unlink");
  mkdir(s,0755); rmdir(s); drain("mkdir+rmdir");
  printf("rm_watch: %d\n", inotify_rm_watch(fd,wd)); drain("rm_watch");
  printf("rm_watch di nuovo: %d %s\n", inotify_rm_watch(fd,wd), strerror(errno));
  char small[8]; int w2=inotify_add_watch(fd,d,IN_CREATE); int t2=open(f,O_CREAT|O_WRONLY,0644); close(t2);
  printf("read con 8 byte: %zd %s\n", read(fd,small,8), strerror(errno)); drain("dopo");
  unlink(f); rmdir(d); drain("fine"); (void)w2; return 0;}
