# dove i programmi Wayland cercano il socket del compositore (che sta nel kernel)
export XDG_RUNTIME_DIR=/tmp
# GTK e Qt su Frog (come il menu delle applicazioni, stagno --super): Wayland
# diretto; niente OpenGL/Vulkan, che sarebbe Mesa con LLVM (~200 MiB) e senza
# libGLESv2 GTK4 si ferma; niente accessibilita' (nessun bus D-Bus);
# LibreOffice col backend GTK3 (non c'e' X11)
: ${WAYLAND_DISPLAY:=wayland-0}
: ${GDK_BACKEND:=wayland}
: ${GDK_DISABLE:=gl,vulkan}
: ${GSK_RENDERER:=cairo}
: ${NO_AT_BRIDGE:=1}
: ${GTK_A11Y:=none}
: ${QT_QPA_PLATFORM:=wayland}
: ${QT_ACCESSIBILITY:=0}
: ${QT_QUICK_BACKEND:=software}
: ${SAL_USE_VCLPLUGIN:=gtk3}
export WAYLAND_DISPLAY GDK_BACKEND GDK_DISABLE GSK_RENDERER NO_AT_BRIDGE GTK_A11Y
export QT_QPA_PLATFORM QT_ACCESSIBILITY QT_QUICK_BACKEND SAL_USE_VCLPLUGIN
