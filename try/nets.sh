# 网络盘：这台机器自己当服务器，另起一个用户来登录。source 进来用
serve_nets() {
  mkdir -p /private/tmp/served/{smb,nfs} /private/tmp/mnt/{smb,nfs}; chmod -R 777 /private/tmp/served
  sudo sysadminctl -addUser smbtest -password 'Trial-1234' 2>&1 | tail -1
  sudo pwpolicy -u smbtest -sethashtypes SMB-NT on 2>&1 | tail -1; sudo dscl . -passwd /Users/smbtest 'Trial-1234' 2>&1; sudo sysadminctl -smbGuestAccess on 2>&1 | tail -1
  sudo sharing -a /private/tmp/served/smb -S smb -s 001 -g 001 2>&1
  sudo launchctl enable system/com.apple.smbd; sudo launchctl bootstrap system /System/Library/LaunchDaemons/com.apple.smbd.plist 2>&1; sudo launchctl kickstart -k system/com.apple.smbd 2>&1; sleep 3
  echo "/private/tmp/served/nfs -mapall=$(id -u):$(id -g) 127.0.0.1" | sudo tee /etc/exports; sudo nfsd enable 2>&1; sudo nfsd restart 2>&1; sleep 2
}
mount_smb() { local who; for who in 'smbtest:Trial-1234' 'guest:'; do mount_smbfs "//$who@127.0.0.1/smb" /private/tmp/mnt/smb && echo "SMB 挂上了，用 ${who%%:*}" && return; done; }
mount_nfs_() { sudo mount -t nfs -o resvport,nolocks 127.0.0.1:/private/tmp/served/nfs /private/tmp/mnt/nfs && echo "NFS 挂上了"; }
mounted() { mount | grep -q " on /private/tmp/mnt/$1 "; }
