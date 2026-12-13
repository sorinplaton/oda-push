# Commands to run on the appliance

Log in to the appliance over ssh, then run these there. `/var/www/build` is the
default depot root; change it if yours differs.

## Before the first run

```bash
# 1. the login may use sudo (prints OK; a password prompt here is fine,
#    the script will ask for the same password)
sudo true && echo OK

# 2. the depot exists and has component folders
sudo ls /var/www/build/PROD/COMP

# 3. free space
sudo df -h /var/www/build

# 4. the depot metadata lists the version you are about to copy
sudo grep -c '9\.1\.2\.0' /var/www/build/PROD/metadata/productVersionCatalog/v1/productVersionCatalog.json

# 5. nginx is running
systemctl is-active nginx
```

If step 1 fails, that login is not allowed to use sudo and the script cannot
run with it. If step 4
prints `0`, the depot does not know that version yet: refresh the metadata with
the VCF Download Tool first, or the copied files will not be offered.

## After a copy

```bash
# 1. no leftover partial files (prints nothing)
sudo find /var/www/build -name '*.part'

# 2. everything is readable by nginx (prints nothing)
sudo -u nginx find /var/www/build/PROD ! -readable

# 3. a copied file is served: expect "200"
#    replace the path with one file the script copied
curl -s -o /dev/null -w '%{http_code}\n' -I \
  http://localhost/PROD/COMP/VCF_LICENSE_SERVER/<file name>
```

If the appliance serves the depot over https or asks for a depot login, use
`https://` and add `-k -u <depot user>` to the curl command.

## Reset permissions on the whole depot

Only needed if step 2 above prints files. The script already sets owner and
mode on the files it copies.

```bash
sudo chown -R nginx:nginx /var/www
sudo chmod -R 750 /var/www
sudo chmod g+s /var/www
```

## Undo a copy

The script never deletes. To remove a file it copied, take its path from the
run log in `logs/` on the source machine, then on the appliance:

```bash
sudo rm /var/www/build/PROD/COMP/<COMPONENT>/<file name>
```
