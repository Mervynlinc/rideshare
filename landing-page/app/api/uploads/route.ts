import { getDownloadUrl, putObject } from "@/lib/storage";

export const runtime = "nodejs";
export const dynamic = "force-dynamic";

const MAX_BYTES = 5 * 1024 * 1024;
const EXTENSIONS: Record<string, string> = {
  "image/png": "png",
  "image/jpeg": "jpg",
  "image/webp": "webp",
  "image/gif": "gif",
};

export async function POST(request: Request) {
  let form: FormData;
  try {
    form = await request.formData();
  } catch {
    return Response.json({ error: "invalid_form" }, { status: 400 });
  }

  const file = form.get("file");
  if (!(file instanceof File)) {
    return Response.json({ error: "file_required" }, { status: 400 });
  }

  const extension = EXTENSIONS[file.type];
  if (!extension) {
    return Response.json(
      { error: "unsupported_type" },
      { status: 415 },
    );
  }

  if (file.size === 0 || file.size > MAX_BYTES) {
    return Response.json({ error: "invalid_size" }, { status: 413 });
  }

  const key = `issues/${new Date().toISOString().slice(0, 10)}/${crypto.randomUUID()}.${extension}`;

  try {
    await putObject(key, new Uint8Array(await file.arrayBuffer()), file.type);
    return Response.json({ ok: true, key, url: await getDownloadUrl(key) });
  } catch (error) {
    console.error("Failed to upload issue screenshot:", error);
    return Response.json({ error: "storage_unavailable" }, { status: 500 });
  }
}
