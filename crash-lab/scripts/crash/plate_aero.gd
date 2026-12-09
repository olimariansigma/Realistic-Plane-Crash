class_name PlateAero
extends RefCounted
## Air loads on a loose box-shaped fragment (a skin panel, a spar, a shard),
## treated as a flat plate across its two largest dimensions.
##
## - Normal force: C_n = 1.2 sin(alpha) on the plate area (Hoerner's flat
##   plate, 1.17-1.2 broadside), i.e. F = -0.6 rho A |v| (v . n) n.
## - Skin friction along the plate, C_f = 0.02 per side.
## - The force acts at the centre of pressure, which sits a quarter of the
##   plate's length ahead of its centre at grazing incidence and moves to the
##   centre broadside: x_cp = L/4 (1 - sin(alpha)). That offset is what makes
##   a panel flip over, flutter and autorotate instead of falling like a brick.
## - Rotational drag of a plate spinning about its centre:
##   integral of 0.6 rho (w r)^2 r over both halves = 0.019 rho A L^3 w^2.
## Each impulse is capped at half the momentum it acts against, so even a
## light, broad panel never has its motion reversed by one explicit step.

const CN := 1.2
const CF := 0.04
const SPIN_DRAG := 0.019


static func apply(body: RigidBody3D, size: Vector3, rho: float, wind: Vector3, dt: float) -> void:
	var v := body.linear_velocity - wind
	var speed_sq := v.length_squared()
	var w := body.angular_velocity
	var b := body.global_transform.basis.orthonormalized()
	var m := body.mass
	# Thin axis = plate normal; the other two span the plate.
	var n: Vector3
	var area: float
	var span: float
	if size.x <= size.y and size.x <= size.z:
		n = b.x
		area = size.y * size.z
		span = maxf(size.y, size.z)
	elif size.y <= size.z:
		n = b.y
		area = size.x * size.z
		span = maxf(size.x, size.z)
	else:
		n = b.z
		area = size.x * size.y
		span = maxf(size.x, size.y)
	if speed_sq > 0.25:
		var speed := sqrt(speed_sq)
		var vn := v.dot(n)
		var sin_a := absf(vn) / speed
		var fn := n * (-0.5 * rho * CN * area * speed * vn)
		var max_fn := 0.5 * m * absf(vn) / dt
		if fn.length() > max_fn:
			fn = fn.normalized() * max_fn
		var vt := v - n * vn
		var vt_len := vt.length()
		var at := Vector3.ZERO
		if vt_len > 0.05:
			var along := vt / vt_len
			# Plate length in the direction of the slide.
			var length := absf(along.dot(b.x)) * size.x + absf(along.dot(b.y)) * size.y \
					+ absf(along.dot(b.z)) * size.z
			at = along * (length * 0.25 * (1.0 - sin_a))
			var ft := vt * (-0.5 * rho * CF * area * speed)
			var max_ft := 0.5 * m * vt_len / dt
			if ft.length() > max_ft:
				ft = ft.normalized() * max_ft
			body.apply_central_force(ft)
		body.apply_force(fn, at)
	var w_sq := w.length_squared()
	if w_sq > 0.01:
		var w_len := sqrt(w_sq)
		var tau := SPIN_DRAG * rho * area * span * span * span * w_sq
		# Never more than half the spin in one step (inertia of a plate about
		# its short axis, m L^2 / 12, as the conservative bound).
		var max_tau := 0.5 * w_len * m * span * span / 12.0 / dt
		body.apply_torque(w * (-minf(tau, max_tau) / w_len))
