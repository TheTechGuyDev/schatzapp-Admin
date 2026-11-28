// SchatzApp Admin Panel: "admin-users" Edge Function.
//
// Privileged admin-account actions that need the service role (creating Auth
// users, removing authenticator factors). The service_role key only lives
// here, in Supabase's own environment. It is never sent to the browser.
//
// Every call must come from a signed-in admin who passed MFA (aal2) and has
// the right permission. The check runs with the caller's own JWT through the
// same SQL functions the panel uses, so the database stays the single source
// of truth for permissions.
//
// Actions (POST JSON { action, ... }):
//   invite     { email, full_name, role_id, reason }  needs admins.create
//   resend     { user_id }                            needs admins.create
//   reset_mfa  { user_id, reason }                    needs admins.manage
//
// Secrets: ADMIN_APP_URL (optional) = where invite / reset links land,
// e.g. https://thetechguydev.github.io/schatzapp-Admin/

import { createClient } from "npm:@supabase/supabase-js@2";

const SUPABASE_URL = Deno.env.get("SUPABASE_URL")!;
const SERVICE_KEY = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!;
const ANON_KEY = Deno.env.get("SUPABASE_ANON_KEY")!;
const APP_URL =
  Deno.env.get("ADMIN_APP_URL") ??
  "https://thetechguydev.github.io/schatzapp-Admin/";

const service = createClient(SUPABASE_URL, SERVICE_KEY, {
  auth: { persistSession: false, autoRefreshToken: false },
});

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers":
    "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};

function reply(body: unknown, status = 200) {
  return new Response(JSON.stringify(body), {
    status,
    headers: { ...cors, "Content-Type": "application/json" },
  });
}

function fail(message: string, status = 400) {
  return reply({ error: message }, status);
}

/** Caller's client (their JWT) and id; null when not an MFA-verified admin. */
async function caller(req: Request, permission: string) {
  const auth = req.headers.get("Authorization") ?? "";
  if (!auth.startsWith("Bearer ")) return null;
  const client = createClient(SUPABASE_URL, ANON_KEY, {
    global: { headers: { Authorization: auth } },
    auth: { persistSession: false, autoRefreshToken: false },
  });
  const { data: u } = await client.auth.getUser();
  if (!u?.user) return null;
  const { data: ok, error } = await client.rpc("admin_has_perm", {
    p: permission,
  });
  if (error || ok !== true) return null;
  return { client, id: u.user.id };
}

async function isSuperTarget(userId: string) {
  const { data } = await service
    .from("admin_users")
    .select("role_id, admin_roles!inner(is_super)")
    .eq("user_id", userId)
    .maybeSingle();
  // deno-lint-ignore no-explicit-any
  return (data as any)?.admin_roles?.is_super === true;
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return fail("POST only", 405);

  let body: Record<string, string>;
  try {
    body = await req.json();
  } catch {
    return fail("Invalid JSON");
  }

  try {
    switch (body.action) {
      case "invite": {
        const me = await caller(req, "admins.create");
        if (!me) return fail("Not allowed", 403);
        const email = (body.email ?? "").trim().toLowerCase();
        const name = (body.full_name ?? "").trim();
        const reason = (body.reason ?? "").trim();
        if (!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(email)) {
          return fail("Enter a valid email address.");
        }
        if (name.length < 3) return fail("Enter the admin's full name.");
        if (reason.length < 10) {
          return fail("A reason of at least 10 characters is required.");
        }

        const { data: role } = await service
          .from("admin_roles")
          .select("id, is_super, active")
          .eq("id", body.role_id)
          .maybeSingle();
        if (!role || role.is_super || !role.active) {
          return fail("Pick an active role. Super Admin cannot be invited.");
        }

        const { data: invited, error } =
          await service.auth.admin.inviteUserByEmail(email, {
            redirectTo: APP_URL,
            data: { full_name: name, admin_invite: true },
          });
        if (error || !invited?.user) {
          const msg = (error?.message ?? "").toLowerCase();
          if (msg.includes("already") || msg.includes("registered")) {
            return fail(
              "This email already has a SchatzApp account. Use a separate " +
                "work email for admin access.",
            );
          }
          return fail("Could not send the invite. Try again.");
        }

        const { error: regErr } = await service.rpc("admin_register_invite", {
          p_user: invited.user.id,
          p_email: email,
          p_name: name,
          p_role: body.role_id,
          p_invited_by: me.id,
          p_reason: reason,
        });
        if (regErr) {
          // Roll back the Auth user so a half-made admin never exists.
          await service.auth.admin.deleteUser(invited.user.id);
          return fail(regErr.message);
        }
        return reply({ ok: true, user_id: invited.user.id });
      }

      case "resend": {
        const me = await caller(req, "admins.create");
        if (!me) return fail("Not allowed", 403);
        const { data: a } = await service
          .from("admin_users")
          .select("email, status")
          .eq("user_id", body.user_id)
          .maybeSingle();
        if (!a) return fail("Admin not found", 404);
        if (a.status !== "invited") {
          return fail("This admin already accepted the invite.");
        }
        const { error } = await service.auth.admin.inviteUserByEmail(a.email, {
          redirectTo: APP_URL,
        });
        if (error) {
          // Already-confirmed users get a password reset link instead.
          await service.auth.resetPasswordForEmail(a.email, {
            redirectTo: APP_URL,
          });
        }
        await service.rpc("admin_log_as", {
          p_admin: me.id,
          p_action: "Resent Invite",
          p_module: "Roles & Permissions",
          p_description: "Invite email sent again to " + a.email,
          p_reason: null,
          p_target_user: body.user_id,
        });
        return reply({ ok: true });
      }

      case "reset_mfa": {
        const me = await caller(req, "admins.manage");
        if (!me) return fail("Not allowed", 403);
        const reason = (body.reason ?? "").trim();
        if (reason.length < 10) {
          return fail("A reason of at least 10 characters is required.");
        }
        if (body.user_id === me.id) {
          return fail("You cannot reset your own authenticator.");
        }
        if (await isSuperTarget(body.user_id)) {
          return fail(
            "A Super Admin's authenticator is reset through the " +
              "dual-approval process.",
            403,
          );
        }
        const { data: factors, error } =
          await service.auth.admin.mfa.listFactors({ userId: body.user_id });
        if (error) return fail("Could not read the admin's factors.");
        for (const f of factors?.factors ?? []) {
          await service.auth.admin.mfa.deleteFactor({
            userId: body.user_id,
            id: f.id,
          });
        }
        await service.rpc("admin_log_as", {
          p_admin: me.id,
          p_action: "Reset Authenticator",
          p_module: "Security",
          p_description: "Authenticator removed; admin must enrol again",
          p_reason: reason,
          p_target_user: body.user_id,
        });
        return reply({ ok: true });
      }

      default:
        return fail("Unknown action");
    }
  } catch (e) {
    console.error(e);
    return fail("Something went wrong", 500);
  }
});
