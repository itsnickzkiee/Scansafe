"""Read-only TextBee readiness probe. No sends, no DB writes, no credential output."""
import os, sys, json, re, getpass
from datetime import datetime, timezone
from urllib.request import Request, build_opener, HTTPRedirectHandler
from urllib.error import HTTPError, URLError

class NoRedirect(HTTPRedirectHandler):
    def redirect_request(self,*args,**kwargs):
        return None

def assess(device, now):
    flags=[]
    if device.get("enabled") is not True: flags.append("Gateway not confirmed enabled")
    if device.get("heartbeatEnabled") is not True: flags.append("Heartbeat not confirmed enabled")
    interval=device.get("heartbeatIntervalMinutes")
    try:
        raw=device.get("lastHeartbeat")
        stamp=datetime.fromisoformat(raw.replace("Z","+00:00"))
        minutes=(now-stamp).total_seconds()/60
        fresh=type(interval) in (int,float) and 0<interval<=1440 and 0<=minutes<=interval
    except (ValueError,TypeError,AttributeError,OverflowError):
        minutes=None; fresh=False
    if not fresh: flags.append("Heartbeat stale, future-dated or missing")
    network=device.get("networkInfo")
    if not isinstance(network,dict) or network.get("networkType") not in ("wifi","cellular"):
        flags.append("Internet connection not confirmed")
    sim=device.get("simInfo")
    sims=sim.get("sims",[]) if isinstance(sim,dict) else []
    if not isinstance(sims,list) or not any(isinstance(s,dict) and s.get("serviceState")=="IN_SERVICE" for s in sims):
        flags.append("No SIM confirmed in service")
    power=device.get("powerInfo")
    if isinstance(power,dict) and (power.get("isPowerSaveMode") is True or power.get("isDeviceIdleMode") is True or power.get("isIgnoringBatteryOptimizations") is False):
        flags.append("Background operation may be restricted")
    return {"registered_device_confirmed":True,"heartbeat_age_minutes":round(minutes,1) if minutes is not None else None,"readiness":"REVIEW_REQUIRED" if flags else "HEALTH_FIELDS_OK","issues":flags,"sms_permission_and_actual_receipt":"MANUAL_TEST_REQUIRED"}

def main():
    key=os.environ.get("TEXTBEE_API_KEY")
    device_id=os.environ.get("TEXTBEE_DEVICE_ID")
    if not key or not device_id:
        if not sys.stdin.isatty():
            print("BLOCKED: TextBee credentials unavailable in this terminal. Run interactively.")
            return 2
        key=key or getpass.getpass("TextBee API key (hidden): ").strip()
        device_id=device_id or getpass.getpass("Gateway device ID (hidden): ").strip()
    if not key or not re.fullmatch(r"[a-fA-F0-9]{24}",device_id):
        print("BLOCKED: Missing key or invalid device ID.")
        return 2
    req=Request("https://api.textbee.dev/api/v1/gateway/devices/"+device_id,headers={"x-api-key":key,"Accept":"application/json"},method="GET")
    try:
        with build_opener(NoRedirect()).open(req,timeout=15) as response:
            payload=json.loads(response.read(262145))
        d=payload.get("data")
        if not isinstance(d,dict) or d.get("_id")!=device_id:
            print("BLOCKED: Device identity not confirmed.")
            return 2
        report=assess(d,datetime.now(timezone.utc))
        print(json.dumps(report,indent=2))
        return 0 if report["readiness"]=="HEALTH_FIELDS_OK" else 2
    except HTTPError as exc:
        print("BLOCKED: Provider HTTP status "+str(exc.code))
    except (URLError,TimeoutError,ValueError,TypeError,OSError,AttributeError):
        print("BLOCKED: Provider response unavailable or invalid.")
    return 2

if __name__=="__main__":
    sys.exit(main())
