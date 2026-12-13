import {
  GetObjectCommand,
  PutObjectCommand,
  S3Client,
} from "@aws-sdk/client-s3";
import { getSignedUrl } from "@aws-sdk/s3-request-presigner";

/**
 * Server-only Neon Object Storage client.
 *
 * Neon injects AWS-standard env vars (AWS_ACCESS_KEY_ID, AWS_SECRET_ACCESS_KEY,
 * AWS_ENDPOINT_URL_S3, AWS_REGION), so the SDK picks up credentials and region
 * automatically. Neon requires path-style addressing.
 */
export const BUCKET = process.env.NEON_STORAGE_BUCKET ?? "uploads";

const globalForS3 = globalThis as unknown as { __neonS3?: S3Client };

export function getS3(): S3Client {
  if (globalForS3.__neonS3) {
    return globalForS3.__neonS3;
  }

  const endpoint = process.env.AWS_ENDPOINT_URL_S3;
  const region = process.env.AWS_REGION;
  if (!endpoint || !region) {
    throw new Error("Neon object storage env vars are not set");
  }

  globalForS3.__neonS3 = new S3Client({
    endpoint,
    region,
    forcePathStyle: true,
  });
  return globalForS3.__neonS3;
}

export async function putObject(
  key: string,
  body: Uint8Array,
  contentType: string,
): Promise<void> {
  await getS3().send(
    new PutObjectCommand({
      Bucket: BUCKET,
      Key: key,
      Body: body,
      ContentType: contentType,
      CacheControl: "private, max-age=0",
    }),
  );
}

export async function getDownloadUrl(
  key: string,
  expiresIn = 86_400,
): Promise<string> {
  return getSignedUrl(
    getS3(),
    new GetObjectCommand({ Bucket: BUCKET, Key: key }),
    { expiresIn },
  );
}
