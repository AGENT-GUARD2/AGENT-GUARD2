import { serve } from "./service.mjs";

export const handler = awslambda.streamifyResponse(
  async (event, stream, context) => {
    const started = Date.now();
    try {
      await serve(event, stream, (raw, metadata) =>
        awslambda.HttpResponseStream.from(raw, metadata),
      );
    } finally {
      console.info(
        JSON.stringify({
          service: "agent-guard-stream",
          requestId: context.awsRequestId,
          durationMs: Date.now() - started,
        }),
      );
    }
  },
);
