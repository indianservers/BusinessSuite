import { useEffect, useState } from "react";
import { api } from "@/services/api";
import { Button } from "@/components/ui/button";
import { Input } from "@/components/ui/input";
import { workspaceError } from "../pages/workspaceTypes";

type Named = { id: number; name: string };
type Role = {
  name: string;
  members: number[];
  permissions: Record<string, string>;
};
type Policy = {
  version: number;
  restricted: number[];
  roles: Role[];
  members: Named[];
};

export default function FieldRoles({
  projects,
  fields,
}: {
  projects: Named[];
  fields: (Named & { project_id: number | null })[];
}) {
  const [project, choose] = useState("");
  return (
    <details className="rounded-xl border bg-card p-4">
      <summary className="cursor-pointer font-semibold">
        Project field permissions
      </summary>
      <p className="my-3 text-sm">
        Project managers retain access. Other members need an assigned role to
        see restricted fields. Edit access still requires permission to edit the
        record.
      </p>
      <label>
        Project
        <select
          className="ml-2 rounded border bg-background p-2"
          value={project}
          onChange={(e) => choose(e.target.value)}
        >
          <option value="">Choose project</option>
          {projects.map((p) => (
            <option key={p.id} value={p.id}>
              {p.name}
            </option>
          ))}
        </select>
      </label>
      {projects.some((p) => String(p.id) === project) && (
        <Matrix
          key={project}
          project={project}
          fields={fields.filter((f) => f.project_id === Number(project))}
        />
      )}
    </details>
  );
}

function Matrix({ project, fields }: { project: string; fields: Named[] }) {
  const url = "/project-management/projects/" + project + "/field-roles";
  const [data, set] = useState<Policy>();
  const [error, fail] = useState(""),
    [busy, lock] = useState(false),
    [saved, confirm] = useState(false);
  useEffect(() => {
    let active = true;
    api
      .get<Policy>(url, { recordCache: false })
      .then((r) => {
        if (active) set(r.data);
      })
      .catch((e) => {
        if (active) fail(workspaceError(e));
      });
    return () => {
      active = false;
    };
  }, [url]);
  if (!data) return <p>{error || "Loading permissions…"}</p>;
  const change = (patch: Partial<Policy>) => {
    confirm(false);
    set({ ...data, ...patch });
  };
  const update = (i: number, patch: Partial<Role>) =>
    change({
      roles: data.roles.map((r, j) => (i === j ? { ...r, ...patch } : r)),
    });
  const toggle = (list: number[], id: number) =>
    list.includes(id) ? list.filter((x) => x !== id) : [...list, id];
  return (
    <fieldset disabled={busy} className="mt-4 space-y-3">
      <legend className="font-medium">Restricted project fields</legend>
      {!fields.length && (
        <p>Create a project-specific field to manage its access.</p>
      )}
      {fields.map((f) => (
        <label className="mr-4 inline-block" key={f.id}>
          <input
            type="checkbox"
            checked={data.restricted.includes(f.id)}
            onChange={() => {
              const restricted = toggle(data.restricted, f.id);
              change({
                restricted,
                roles: data.roles.map((r) => ({
                  ...r,
                  permissions: Object.fromEntries(
                    Object.entries(r.permissions).filter(([key]) =>
                      restricted.includes(Number(key)),
                    ),
                  ),
                })),
              });
            }}
          />{" "}
          {f.name}
        </label>
      ))}
      {data.roles.map((role, i) => (
        <section key={i} className="space-y-3 rounded-lg border p-3">
          <label>
            Role name
            <Input
              maxLength={60}
              value={role.name}
              onChange={(e) => update(i, { name: e.target.value })}
            />
          </label>
          <details>
            <summary>Assigned members ({role.members.length})</summary>
            <div className="max-h-40 overflow-auto">
              {data.members.map((m) => (
                <label className="block" key={m.id}>
                  <input
                    type="checkbox"
                    checked={role.members.includes(m.id)}
                    onChange={() =>
                      update(i, { members: toggle(role.members, m.id) })
                    }
                  />{" "}
                  {m.name}
                </label>
              ))}
            </div>
          </details>
          {fields
            .filter((f) => data.restricted.includes(f.id))
            .map((f) => (
              <label
                className="flex items-center justify-between gap-2"
                key={f.id}
              >
                {f.name}
                <select
                  className="rounded border bg-background p-2"
                  value={role.permissions[f.id] || ""}
                  onChange={(e) => {
                    const permissions = { ...role.permissions };
                    if (e.target.value) permissions[f.id] = e.target.value;
                    else delete permissions[f.id];
                    update(i, { permissions });
                  }}
                >
                  <option value="">No grant</option>
                  <option value="read">Read</option>
                  <option value="edit">Edit</option>
                </select>
              </label>
            ))}
          <Button
            type="button"
            variant="outline"
            onClick={() =>
              change({ roles: data.roles.filter((_, j) => i !== j) })
            }
          >
            Remove role
          </Button>
        </section>
      ))}
      <div className="flex flex-wrap gap-3">
        <Button
          type="button"
          variant="outline"
          onClick={() =>
            change({
              roles: [
                ...data.roles,
                { name: "", members: [], permissions: {} },
              ],
            })
          }
        >
          Add role
        </Button>
        <Button
          type="button"
          disabled={data.roles.some((r) => !r.name.trim())}
          onClick={async () => {
            lock(true);
            fail("");
            confirm(false);
            try {
              const { version, roles, restricted } = data;
              const r = await api.put(url, { version, roles, restricted });
              set({ ...data, version: r.data.version });
              confirm(true);
            } catch (e) {
              fail(workspaceError(e));
            } finally {
              lock(false);
            }
          }}
        >
          Save permissions
        </Button>
      </div>
      {error && <p role="alert">{error}</p>}
      {saved && <p role="status">Permissions saved.</p>}
    </fieldset>
  );
}
