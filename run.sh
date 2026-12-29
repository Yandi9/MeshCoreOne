git config --global credential.helper ""
while security delete-internet-password -s github.com > /dev/null 2>&1; do echo "removed the saved login"; done
pkill -x SecurityAgent
bash carplay.sh
