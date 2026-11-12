// gtkdemo: un programma GTK 3 vero (la libgtk-3 di Ubuntu, non ricompilata).
// Etichetta, casella di testo, bottone, lista a tendina (un popup) e un menu.
// Stampa cio' che succede, per i test. Niente header GTK sul PC che compila:
// le poche funzioni usate sono dichiarate a mano.
#include <stdio.h>
#include <string.h>

typedef struct _W GtkWidget;
typedef void (*GCallback)(void);
void gtk_init(int *, char ***);
GtkWidget *gtk_window_new(int);
void gtk_window_set_title(GtkWidget *, const char *);
void gtk_window_set_default_size(GtkWidget *, int, int);
GtkWidget *gtk_box_new(int, int);
void gtk_box_pack_start(GtkWidget *, GtkWidget *, int, int, unsigned);
GtkWidget *gtk_label_new(const char *);
void gtk_label_set_text(GtkWidget *, const char *);
GtkWidget *gtk_entry_new(void);
const char *gtk_entry_get_text(GtkWidget *);
GtkWidget *gtk_button_new_with_label(const char *);
GtkWidget *gtk_combo_box_text_new(void);
void gtk_combo_box_text_append_text(GtkWidget *, const char *);
char *gtk_combo_box_text_get_active_text(GtkWidget *);
void gtk_combo_box_set_active(GtkWidget *, int);
GtkWidget *gtk_menu_bar_new(void);
GtkWidget *gtk_menu_new(void);
GtkWidget *gtk_menu_item_new_with_label(const char *);
void gtk_menu_item_set_submenu(GtkWidget *, GtkWidget *);
void gtk_menu_shell_append(GtkWidget *, GtkWidget *);
void gtk_container_add(GtkWidget *, GtkWidget *);
void gtk_container_set_border_width(GtkWidget *, unsigned);
void gtk_widget_show_all(GtkWidget *);
void gtk_main(void);
void gtk_main_quit(void);
unsigned long g_signal_connect_data(void *, const char *, GCallback, void *, void *, int);
#define CONNECT(o, s, f, d) g_signal_connect_data(o, s, (GCallback)(f), d, 0, 0)

static GtkWidget *label, *entry, *combo;
static int clicks;

static void on_click(GtkWidget *b, void *d) {
    char t[160];
    snprintf(t, sizeof t, "Clic numero %d: \"%s\"", ++clicks, gtk_entry_get_text(entry));
    gtk_label_set_text(label, t);
    printf("gtk: %s\n", t); fflush(stdout);
}
static void on_changed(GtkWidget *e, void *d) { printf("gtk: testo \"%s\"\n", gtk_entry_get_text(e)); fflush(stdout); }
static void on_combo(GtkWidget *c, void *d) {
    char *s = gtk_combo_box_text_get_active_text(c);
    printf("gtk: scelta %s\n", s ? s : "-"); fflush(stdout);
}
static void on_quit(GtkWidget *w, void *d) { printf("gtk: esco\n"); fflush(stdout); gtk_main_quit(); }
static int on_map(GtkWidget *w, void *ev, void *d) { printf("gtk: finestra mostrata\n"); fflush(stdout); return 0; }

int main(int argc, char **argv) {
    gtk_init(&argc, &argv);
    GtkWidget *win = gtk_window_new(0);
    gtk_window_set_title(win, "GTK su Frog");
    gtk_window_set_default_size(win, 360, 220);
    GtkWidget *box = gtk_box_new(1, 6);
    gtk_container_add(win, box);

    GtkWidget *bar = gtk_menu_bar_new(), *file = gtk_menu_item_new_with_label("File");
    GtkWidget *menu = gtk_menu_new(), *quit = gtk_menu_item_new_with_label("Esci");
    gtk_menu_shell_append(menu, quit);
    gtk_menu_item_set_submenu(file, menu);
    gtk_menu_shell_append(bar, file);
    gtk_box_pack_start(box, bar, 0, 0, 0);

    label = gtk_label_new("Ciao da GTK 3");
    entry = gtk_entry_new();
    GtkWidget *button = gtk_button_new_with_label("Premi");
    combo = gtk_combo_box_text_new();
    gtk_combo_box_text_append_text(combo, "rana");
    gtk_combo_box_text_append_text(combo, "rospo");
    gtk_combo_box_text_append_text(combo, "girino");
    gtk_combo_box_set_active(combo, 0);
    gtk_box_pack_start(box, label, 1, 1, 0);
    gtk_box_pack_start(box, entry, 0, 0, 0);
    gtk_box_pack_start(box, combo, 0, 0, 0);
    gtk_box_pack_start(box, button, 0, 0, 0);

    CONNECT(button, "clicked", on_click, 0);
    CONNECT(entry, "changed", on_changed, 0);
    CONNECT(combo, "changed", on_combo, 0);
    CONNECT(quit, "activate", on_quit, 0);
    CONNECT(win, "destroy", on_quit, 0);
    CONNECT(win, "map-event", on_map, 0);
    gtk_widget_show_all(win);
    gtk_main();
    return 0;
}
