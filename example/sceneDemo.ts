import MunimMetalkit, {
  type LightingDescriptor,
  type SceneDescriptor,
} from "munim-metalkit";

const CUBE_FACES = [
  [1, 2, 3, 4],
  [6, 5, 8, 7],
  [5, 1, 4, 8],
  [2, 6, 7, 3],
  [4, 3, 7, 8],
  [5, 6, 2, 1],
];

/** A cube around the origin with texture coordinates on every face. */
const CUBE_OBJ = [
  "v -1 -1 1\nv 1 -1 1\nv 1 1 1\nv -1 1 1",
  "v -1 -1 -1\nv 1 -1 -1\nv 1 1 -1\nv -1 1 -1",
  "vt 0 1\nvt 1 1\nvt 1 0\nvt 0 0",
  ...CUBE_FACES.map((f) => `f ${f.map((v, i) => `${v}/${i + 1}`).join(" ")}`),
].join("\n");

export const SCENE_LIGHTING: LightingDescriptor = {
  ambientColor: { red: 0.35, green: 0.35, blue: 0.35 },
  directionalColor: { red: 0.8, green: 0.8, blue: 0.8 },
  directionalDirection: { x: -0.3, y: -0.4, z: -1 },
  pointLights: [
    {
      position: { x: 2, y: 2, z: 2 },
      color: { red: 0.3, green: 0.5, blue: 1 },
      attenuation: { quadratic: 0.2 },
    },
  ],
};

export type SceneResources = {
  scene: SceneDescriptor;
  release(): Promise<void>;
};

/** A lit cube whose texture is a 2D canvas drawn with `drawText2D` and friends. */
export async function createScene(): Promise<SceneResources> {
  const bytes = new Uint8Array(CUBE_OBJ.length);
  for (let i = 0; i < bytes.length; i++) bytes[i] = CUBE_OBJ.charCodeAt(i);
  const [mesh, canvas] = await Promise.all([
    MunimMetalkit.loadMeshFromData(bytes, "obj"),
    MunimMetalkit.createCanvas2D(256, 256),
  ]);
  const white = { red: 1, green: 1, blue: 1, alpha: 1 };
  await Promise.all([
    MunimMetalkit.clearCanvas2D(canvas.id, {
      red: 1,
      green: 0.45,
      blue: 0.1,
      alpha: 1,
    }),
    MunimMetalkit.drawRectangle2D(
      canvas.id,
      { x: 8, y: 8, width: 240, height: 240 },
      { color: white, width: 8, joinStyle: "round" },
    ),
    MunimMetalkit.drawText2D(
      canvas.id,
      "Metal",
      { x: 128, y: 60 },
      {
        fontSize: 64,
        fontWeight: "bold",
        alignment: "center",
        baseline: "middle",
        color: white,
      },
    ),
  ]);
  return {
    scene: {
      meshes: [mesh],
      materials: [
        {
          diffuseColor: white,
          specularColor: { red: 0.2, green: 0.2, blue: 0.2 },
          diffuseTexture: canvas.texture,
        },
      ],
    },
    async release() {
      await Promise.all([
        MunimMetalkit.releaseMesh(mesh.id),
        MunimMetalkit.releaseCanvas2D(canvas.id),
      ]);
    },
  };
}
