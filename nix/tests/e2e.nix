{ pkgs, module }:

# End-to-end NixOS VM test: boot the full PwnDoc stack (FerretDB + LanguageTool +
# backend + nginx), then drive the REST API to create the first admin account and
# a document (audit), and assert the document was actually created.
pkgs.testers.runNixOSTest {
  name = "pwndoc-e2e";

  nodes.machine = { ... }: {
    imports = [ module ];

    services.pwndoc.enable = true;
    services.pwndoc.domain = "localhost";
    services.pwndoc.port = 8443;
    services.pwndoc.database.backend = "ferretdb";

    # LanguageTool runs a JVM; give the VM room.
    virtualisation.memorySize = 3072;
    virtualisation.diskSize = 6144;

    environment.systemPackages = [ pkgs.curl pkgs.jq ];
  };

  testScript = ''
    import json

    BASE = "https://localhost:8443/api"
    JAR = "/tmp/cookies.txt"

    def api(method, path, data=None, jar=True):
        cmd = f"curl -sk -X {method} -w '\\n%{{http_code}}'"
        if jar:
            cmd += f" -c {JAR} -b {JAR}"
        if data is not None:
            cmd += " -H 'Content-Type: application/json' -d " + repr(json.dumps(data))
        cmd += f" '{BASE}{path}'"
        out = machine.succeed(cmd)
        body, _, code = out.rpartition("\n")
        return int(code), body

    start_all()

    machine.wait_for_unit("ferretdb.service")
    machine.wait_for_unit("pwndoc-backend.service")
    machine.wait_for_unit("nginx.service")
    machine.wait_for_open_port(27017)
    machine.wait_for_open_port(4242)
    machine.wait_for_open_port(8443)

    # Backend is ready once it answers the (public) init check with datas=true.
    def init_ready(_):
        code, body = api("GET", "/users/init")
        return code == 200 and json.loads(body)["datas"] is True
    retry(init_ready)

    # 1. Create the first admin account (password meets the policy).
    code, body = api("POST", "/users/init", {
        "username": "admin",
        "password": "Admin1234",
        "firstname": "Pwn",
        "lastname": "Doc",
    })
    assert code == 201, f"init failed: {code} {body}"

    # 2. Log in explicitly (also refreshes the auth cookie in the jar).
    code, body = api("POST", "/users/token", {
        "username": "admin",
        "password": "Admin1234",
    })
    assert code == 200, f"login failed: {code} {body}"

    # 3. Seed prerequisites required before an audit can be created.
    code, body = api("POST", "/data/languages", {"locale": "en", "language": "English"})
    assert code == 201, f"create language failed: {code} {body}"

    code, body = api("POST", "/data/audit-types", {"name": "Pentest", "templates": []})
    assert code == 201, f"create audit-type failed: {code} {body}"

    # 4. Create the document (audit).
    code, body = api("POST", "/audits", {
        "name": "VM Test Audit",
        "language": "en",
        "auditType": "Pentest",
        "type": "default",
    })
    assert code == 201, f"create audit failed: {code} {body}"
    audit_id = json.loads(body)["datas"]["audit"]["_id"]
    print(f"created audit id={audit_id}")

    # 5. Verify the document exists in the listing and by id.
    code, body = api("GET", "/audits")
    assert code == 200, f"list audits failed: {code} {body}"
    names = [a["name"] for a in json.loads(body)["datas"]]
    assert "VM Test Audit" in names, f"audit not listed: {names}"

    code, body = api("GET", f"/audits/{audit_id}")
    assert code == 200, f"get audit failed: {code} {body}"
    assert json.loads(body)["datas"]["name"] == "VM Test Audit"

    print("PwnDoc e2e: account and document created and verified")
  '';
}
