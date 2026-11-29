export class ImageUploadTooLargeError extends Error {}

export default async function readImageUploadResponse(response, file) {
  if (response.status === 413) {
    const data = await response.json().catch(() => null);
    const limitMiB = data?.limit_mib;
    const limitMessage = Number.isInteger(limitMiB)
      ? `1枚あたりの送信上限は ${limitMiB} MiB です。`
      : '';
    throw new ImageUploadTooLargeError(`${file.name}の容量が大きすぎます。${limitMessage}`);
  }

  const data = await response.json();
  if (!response.ok) {
    throw new Error(data.message || 'Upload failed');
  }
  return data;
}
