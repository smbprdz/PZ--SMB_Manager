--        __     __
-- _|_   (_ ||\/|__) /\ _ _ _ _|   _
--  |    __)||  |__)/--|_| (_(_||_|/_
--                     |

require "SMB_ManagerServer/SMB_ManagerServerStatsAuthority"

SMBManagerServerStatsServer = SMBManagerServerStatsServer or {} -- Staff read path of the statistics the server measured.
local SMB_STATS_SERVER=SMBManagerServerStatsServer -- Server scope.

function SMB_STATS_SERVER.smbReport(module,command,player,payload)
    return SMBManagerServerStatsAuthority.smbOnClientCommand(module,command,player,payload)
end

function SMB_STATS_SERVER.smbQuery(ref)
    return SMBManagerServerStatsAuthority.smbQuery(ref)
end
