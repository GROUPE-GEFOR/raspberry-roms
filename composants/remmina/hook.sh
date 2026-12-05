# Remmina (packaging Debian unstable), lié à notre FreeRDP 3.
# libsso-mib-dev n'est demandé que pour la configuration CMake d'un FreeRDP 3 compilé avec SSO MIB :
# absent de la distribution, notre FreeRDP 3 est compilé sans (voir composants/freerdp3/hook.sh).
drop_builddep_if_missing libsso-mib-dev
